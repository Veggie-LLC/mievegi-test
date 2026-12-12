#!/bin/bash
# モザイクの調整：マスの大きさを固定（約20px）・範囲は顔のまわりだけ少し広げる・誤判定を少し減らす
set -e
python3 - <<'PY'
p='/opt/mievegi/process.py'
s=open(p).read()
start=s.index('def mosaic(img):'); end=s.index('def main():')
new='''def mosaic(img):
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    H, W = img.shape[:2]
    cell = max(8, W // 64)  # 1マスの大きさ（1280px幅で20px）。写真の大きさに対して固定
    n = 0
    for d in dets:
        for (x, y, w, h) in d.detectMultiScale(g, 1.1, 6, minSize=(28, 28)):
            if w > W * 0.4:
                continue  # 写真の4割を超える「顔」は誤判定とみなす
            mx, mt, mb = int(w * 0.2), int(h * 0.35), int(h * 0.15)  # 横は少し、上（髪）は多め、下は少し
            x0, y0 = max(0, x - mx), max(0, y - mt)
            x1, y1 = min(W, x + w + mx), min(H, y + h + mb)
            roi = img[y0:y1, x0:x1]
            sw, sh = max(1, (x1 - x0) // cell), max(1, (y1 - y0) // cell)
            s = cv2.resize(roi, (sw, sh), interpolation=cv2.INTER_AREA)
            img[y0:y1, x0:x1] = cv2.resize(s, (x1 - x0, y1 - y0), interpolation=cv2.INTER_NEAREST)
            n += 1
    return n

'''
s=s[:start]+new+s[end:]
open(p,'w').write(s)
PY
python3 -c "import ast;ast.parse(open('/opt/mievegi/process.py').read())"
echo OK-MOSAIC
