#!/bin/bash
# 顔の見分け方を厳しくする：野菜や袋を顔と間違えてモザイクをかけないように
#  ・確からしさの基準を 0.75 → 0.9 に
#  ・目・鼻・口の位置が「顔の並び」になっているものだけ
#  ・顔にしては大きすぎる（写真の幅の15%超）・形がおかしいものは除く
#  ・まちがいの多い古い見分け方（Haar）には切り替えない
set -e
cp /opt/mievegi/process.py /opt/mievegi/process.py.bak
trap 'cp /opt/mievegi/process.py.bak /opt/mievegi/process.py; echo RESTORED' ERR
python3 - <<'PY'
p='/opt/mievegi/process.py'
s=open(p).read()
start=s.index('def faces_yunet(img):'); end=s.index('def faces_haar(img):')
new='''def _face_like(r):
    x, y, w, h = r[:4]
    if w <= 0 or h <= 0:
        return False
    if not (0.9 <= h / w <= 1.9):
        return False
    rex, rey, lex, ley, nx, ny, rmx, rmy, lmx, lmy = r[4:14]
    ed = abs(lex - rex)
    if not (0.25 * w <= ed <= 0.7 * w):          # 目と目の間
        return False
    if abs(ley - rey) > 0.35 * ed:                # 目がだいたい横に並ぶ
        return False
    if not (min(rex, lex) < nx < max(rex, lex)):  # 鼻が目の間
        return False
    eye_y = (rey + ley) / 2
    if not (ny > eye_y and (rmy + lmy) / 2 > ny):  # 目→鼻→口の順に下へ
        return False
    for px, py in ((rex, rey), (lex, ley), (nx, ny), (rmx, rmy), (lmx, lmy)):
        if not (x - 0.1 * w <= px <= x + 1.1 * w and y - 0.1 * h <= py <= y + 1.1 * h):
            return False
    return True

def faces_yunet(img):
    H, W = img.shape[:2]
    sc = min(1.0, 1280.0 / W)
    small = cv2.resize(img, (int(W * sc), int(H * sc))) if sc < 1 else img
    h, w = small.shape[:2]
    key = (w, h)
    if key not in _yn:
        _yn[key] = cv2.FaceDetectorYN.create(YUNET, '', (w, h), 0.9, 0.3, 50)
    _, res = _yn[key].detect(small)
    out = []
    if res is not None:
        for r in res:
            if not _face_like(r):
                continue
            x, y, bw, bh = [int(v / sc) for v in r[:4]]
            if bw > W * 0.15 or bw < 10:
                continue
            out.append((x, y, bw, bh))
    return out

'''
s=s[:start]+new+s[end:]
a="""    try:
        boxes = faces_yunet(img) if os.path.exists(YUNET) and hasattr(cv2, 'FaceDetectorYN') else faces_haar(img)
    except Exception:
        boxes = faces_haar(img)"""
assert a in s
s=s.replace(a,"""    try:
        boxes = faces_yunet(img) if os.path.exists(YUNET) and hasattr(cv2, 'FaceDetectorYN') else faces_haar(img)
    except Exception:
        boxes = []""")
open(p,'w').write(s)
PY
python3 -c "import sys;sys.path.insert(0,'/opt/mievegi');import process;print('import ok')"
rm -f /var/lib/mievegi/mirror.json
python3 /opt/mievegi/mirror.py >/dev/null 2>&1 || true
python3 - <<'PY'
import json,glob
tot=0;hit=[]
for f in glob.glob('/var/www/mievegi/cam/aws/*/status.json'):
    d=json.load(open(f)); n=d.get('faces',0); tot+=1
    if n: hit.append((f.split('/')[-2][:12],n))
print('folders',tot,'with-faces',len(hit),hit[:10])
PY
echo OK-FACEFIX
