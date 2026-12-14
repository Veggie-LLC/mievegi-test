#!/bin/bash
# 上から撮った写真でも「頭」にモザイクをかける（顔検出YuNetに、人の頭の検出を足す）
#  ・真上からだと目・鼻・口が見えず、顔検出では頭を見逃すため
#  ・人と体の目印（鼻・目・耳・肩）をYOLOv8 poseで探し、頭のまわりを隠す（OpenCVだけで動く。torch不要）
#  ・事前に /opt/mievegi/pose.onnx（yolov8s-pose, 1280）と /opt/mievegi/heads.py を置いておく
#  ・頭の検出が失敗しても、顔検出の結果だけで今まで通り動く
set -e
test -s /opt/mievegi/pose.onnx && test -s /opt/mievegi/heads.py
cp /opt/mievegi/process.py /opt/mievegi/process.py.bak-heads
trap 'cp /opt/mievegi/process.py.bak-heads /opt/mievegi/process.py; echo RESTORED' ERR
python3 - <<'PY'
p='/opt/mievegi/process.py'
s=open(p).read()
a="""    try:
        boxes = faces_yunet(img) if os.path.exists(YUNET) and hasattr(cv2, 'FaceDetectorYN') else faces_haar(img)
    except Exception:
        boxes = []"""
assert a in s
s=s.replace(a, a + """
    try:
        import heads as _heads
        boxes = list(boxes) + _heads.heads(img, '/opt/mievegi/pose.onnx')
    except Exception:
        pass""")
open(p,'w').write(s)
PY
python3 -c "import sys;sys.path.insert(0,'/opt/mievegi');import cv2,heads;im=cv2.imread('/dev/null');print('cv2',cv2.__version__)"
rm -f /var/lib/mievegi/mirror.json
python3 /opt/mievegi/mirror.py >/dev/null 2>&1 || true
echo OK-HEADS
