#!/bin/bash
# 顔の見つけ方を、精度の高いYuNet（OpenCVのAI顔検出）に変える。野菜を顔と間違えにくくする
set -e
curl -fsSL -o /opt/mievegi/yunet.onnx https://github.com/opencv/opencv_zoo/raw/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx
ls -la /opt/mievegi/yunet.onnx
python3 - <<'PY'
p='/opt/mievegi/process.py'
s=open(p).read()
start=s.index('def mosaic(img):'); end=s.index('def main():')
new='''YUNET = '/opt/mievegi/yunet.onnx'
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

def mosaic(img):
    H, W = img.shape[:2]
    cell = max(8, W // 64)  # 1マスの大きさ（1280px幅で20px）。写真の大きさに対して固定
    try:
        boxes = faces_yunet(img) if os.path.exists(YUNET) and hasattr(cv2, 'FaceDetectorYN') else faces_haar(img)
    except Exception:
        boxes = faces_haar(img)
    n = 0
    for (x, y, w, h) in boxes:
        if w <= 0 or h <= 0 or w > W * 0.4:
            continue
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
s=s[:start]+new+s[end:]
open(p,'w').write(s)
PY
python3 -c "import sys;sys.path.insert(0,'/opt/mievegi');import cv2,process;print('cv2',cv2.__version__,'yunet',hasattr(cv2,'FaceDetectorYN'))"
rm -f /var/lib/mievegi/mirror.json
python3 /opt/mievegi/mirror.py
echo OK-YUNET
