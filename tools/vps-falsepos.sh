#!/bin/bash
# モザイクの誤検知を減らす：棚・値札など「いつも同じ場所にある物」を顔と間違えて隠さない
#
# 考え方
#   カメラごとに「いつもの売場（人がいないときの見え方）」を少しずつ覚える。
#   顔らしい物が見つかっても、その場所がいつもの売場と変わっていなければ、棚などの物とみなして隠さない。
#   人が来るとその場所が変わるので、今までどおり隠す。
#
# 安全のための決まり
#   - いつもの売場をまだ覚えていない間（最初の10枚）は、今までどおり全部隠す
#   - 照明が変わるなど写真全体が変わったときも、全部隠す（迷ったら隠す）
#   - 判定でエラーが出たら、全部隠す
#   - 覚えるのは「人がいないときの売場」を小さな白黒にしたもの1枚だけ。元の写真は今までどおり残さない
#
# 使い方: curl -fsSL https://veggie-llc.github.io/mievegi-test/tools/vps-falsepos.sh | sudo bash
set -e
mkdir -p /var/lib/mievegi/bg
chmod 700 /var/lib/mievegi/bg
cp /opt/mievegi/process.py /opt/mievegi/process.py.bak-$(date +%Y%m%d%H%M)
cp /opt/mievegi/mirror.py /opt/mievegi/mirror.py.bak-$(date +%Y%m%d%H%M) 2>/dev/null || true
python3 - <<'PY'
import os
p = '/opt/mievegi/process.py'
s = open(p).read()
if 'BG_DIR' in s:
    print('already patched'); raise SystemExit
start = s.index('YUNET = ') if 'YUNET = ' in s else s.index('def mosaic(img):')
end = s.index('def main():')
new = r'''YUNET = '/opt/mievegi/yunet.onnx'
_yn = {}
def faces_yunet(img):
    H, W = img.shape[:2]
    sc = min(1.0, 1280.0 / W)
    small = cv2.resize(img, (int(W * sc), int(H * sc))) if sc < 1 else img
    h, w = small.shape[:2]
    key = (w, h)
    if key not in _yn:
        _yn[key] = cv2.FaceDetectorYN.create(YUNET, '', (w, h), 0.75, 0.3, 50)
    _, res = _yn[key].detect(small)
    out = []
    if res is not None:
        for r in res:
            x, y, bw, bh = [int(v / sc) for v in r[:4]]
            out.append((x, y, bw, bh))
    return out

def faces_haar(img):
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    return list(dets[0].detectMultiScale(g, 1.1, 8, minSize=(32, 32))) if dets else []

# ---- いつもの売場（棚などの誤検知を隠さないため） ----
import hashlib
import numpy as np
BG_DIR = '/var/lib/mievegi/bg'
BG_W = 320        # 小さくして比べる（軽く・細かい所は覚えない）
BG_READY = 10     # これより少ない間は、いつもの売場が分からないとみなす
DIFF_PX = 25      # 明るさがこれ以上ちがう点を「変わった点」
DIFF_RATE = 0.20  # 枠の中で変わった点がこの割合を超えたら「人が来た」
WHOLE_RATE = 0.40 # 写真全体でこれ以上変わったら（照明など）、全部隠す

def _small(img):
    h, w = img.shape[:2]
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    g = cv2.resize(g, (BG_W, max(1, int(h * BG_W / w))), interpolation=cv2.INTER_AREA)
    return cv2.GaussianBlur(g, (5, 5), 0)

def _bg_path(key):
    return os.path.join(BG_DIR, hashlib.sha1(key.encode('utf-8')).hexdigest()[:16] + '.npz')

def _bg_load(key, shape):
    try:
        z = np.load(_bg_path(key))
        bg, n = z['bg'], int(z['n'])
        if bg.shape == shape:
            return bg.astype(np.int16), n
    except Exception:
        pass
    return None, 0

def _bg_update(key, bg, n, g):
    # 中央値に近づける覚え方：1枚ごとに少しずつ寄せる。人は一時的なので覚えない
    if bg is None:
        bg, n = g.astype(np.int16), 0
    step = 8 if n < BG_READY else 2
    bg = bg + np.clip(g.astype(np.int16) - bg, -step, step)
    tmp = _bg_path(key) + '.tmp.npz'
    np.savez_compressed(tmp, bg=bg.astype(np.uint8), n=n + 1)
    os.replace(tmp, _bg_path(key))

def _keep(boxes, img, key):
    """隠す枠を選ぶ。いつもの売場と変わっていない枠（棚など）は外す。分からないときは全部隠す。"""
    if not key:
        return boxes
    try:
        g = _small(img)
        bg, n = _bg_load(key, g.shape)
        out = boxes
        if bg is not None and n >= BG_READY:
            diff = np.abs(g.astype(np.int16) - bg) > DIFF_PX
            if diff.mean() < WHOLE_RATE:
                sc = g.shape[1] / img.shape[1]
                out = []
                for (x, y, w, h) in boxes:
                    x0, y0 = max(0, int((x - w * 0.2) * sc)), max(0, int((y - h * 0.35) * sc))
                    x1, y1 = int((x + w * 1.2) * sc) + 1, int((y + h * 1.15) * sc) + 1
                    part = diff[y0:y1, x0:x1]
                    if part.size == 0 or part.mean() > DIFF_RATE:
                        out.append((x, y, w, h))
        _bg_update(key, bg, n, g)
        return out
    except Exception as e:
        print('bg check failed, hide all:', e)
        return boxes

def mosaic(img, key=None):
    H, W = img.shape[:2]
    cell = max(8, W // 64)  # 1マスの大きさ（1280px幅で20px）。写真の大きさに対して固定
    try:
        boxes = faces_yunet(img) if os.path.exists(YUNET) and hasattr(cv2, 'FaceDetectorYN') else faces_haar(img)
    except Exception:
        boxes = faces_haar(img)
    boxes = [b for b in boxes if b[2] > 0 and b[3] > 0 and b[2] <= W * 0.4]
    boxes = _keep(boxes, img, key)
    n = 0
    for (x, y, w, h) in boxes:
        mx, mt, mb = int(w * 0.2), int(h * 0.35), int(h * 0.15)  # 横は少し、上（髪）は多め、下は少し
        x0, y0 = max(0, x - mx), max(0, y - mt)
        x1, y1 = min(W, x + w + mx), min(H, y + h + mb)
        if x1 <= x0 or y1 <= y0:
            continue
        roi = img[y0:y1, x0:x1]
        sw, sh = max(1, (x1 - x0) // cell), max(1, (y1 - y0) // cell)
        s = cv2.resize(roi, (sw, sh), interpolation=cv2.INTER_AREA)
        img[y0:y1, x0:x1] = cv2.resize(s, (x1 - x0, y1 - y0), interpolation=cv2.INTER_NEAREST)
        n += 1
    return n

'''
s = s[:start] + new + s[end:]
s = s.replace('faces = mosaic(img)', "faces = mosaic(img, 'own-' + cam)")
open(p, 'w').write(s)
m = '/opt/mievegi/mirror.py'
if os.path.exists(m):
    t = open(m).read()
    t = t.replace('faces = mosaic(img)', "faces = mosaic(img, 'aws-' + folder)")
    open(m, 'w').write(t)
print('patched')
PY
python3 -c "import sys;sys.path.insert(0,'/opt/mievegi');import process;print('import ok')"
grep -n "mosaic(img" /opt/mievegi/process.py /opt/mievegi/mirror.py
echo OK-FALSEPOS
