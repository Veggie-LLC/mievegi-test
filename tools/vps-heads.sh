#!/bin/bash
# 上から撮った写真でも「頭」にモザイクをかける（顔検出YuNetに、人の頭の検出を足す）
#  ・真上からだと目・鼻・口が見えず、顔検出では頭を見逃すため
#  ・人と体の目印（鼻・目・耳・肩）をYOLOv8 poseで探し、頭1つ分だけ隠す（広げない：野菜が隠れない・混んでもモザイクだらけにならない）
#  ・OpenCVだけで動く。torch不要
#  ・使うファイル（heads.py・pose.onnx＝yolov8s-pose 1280）はGitHubから取ってくる
#  ・実行：curl -fsSL https://raw.githubusercontent.com/Veggie-LLC/mievegi-test/main/tools/vps-heads.sh | bash
#  ・頭の検出が失敗しても、顔検出の結果だけで今まで通り動く
set -e
R=https://raw.githubusercontent.com/Veggie-LLC/mievegi-test/main/tools/mosaic
curl -fsSL -o /opt/mievegi/heads.py $R/heads.py
curl -fsSL -o /opt/mievegi/pose.onnx $R/pose.onnx
curl -fsSL -o /tmp/test-people.jpg $R/test-people.jpg
ls -la /opt/mievegi/heads.py /opt/mievegi/pose.onnx
# このサーバーのOpenCV(4.6)はこのモデルを読めないので、onnxruntime を入れる（numpyは今のまま使うので --no-deps）
python3 -c 'import onnxruntime' 2>/dev/null || {
  python3 -m pip --version >/dev/null 2>&1 || { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3-pip; }
  python3 -m pip install -q --break-system-packages --no-deps onnxruntime
}
python3 -c 'import onnxruntime,numpy;print("onnxruntime",onnxruntime.__version__,"numpy",numpy.__version__)'
# 頭検出がこのサーバーで動くか先に確かめる（人が4人写った見本で4つ前後見つかればOK）
cd /opt/mievegi && python3 -c "
import time,cv2,heads
im=cv2.imread('/tmp/test-people.jpg'); t=time.time(); n=heads.mosaic_heads(im,'/opt/mievegi/pose.onnx')
print('cv2',cv2.__version__,'heads',n,'sec',round(time.time()-t,2)); assert n>=3
"
cd /
cp /opt/mievegi/process.py /opt/mievegi/process.py.bak-heads
trap 'cp /opt/mievegi/process.py.bak-heads /opt/mievegi/process.py; echo RESTORED' ERR
python3 - <<'PY'
p='/opt/mievegi/process.py'
s=open(p).read()
assert 'def main():' in s and '_mosaic_faces' not in s
add='''_mosaic_faces = mosaic
def mosaic(img):
    n = _mosaic_faces(img)
    try:  # 上から撮った頭にも、頭1つ分だけモザイク（失敗しても顔の分はそのまま）
        import heads as _heads
        n += _heads.mosaic_heads(img, '/opt/mievegi/pose.onnx')
    except Exception:
        pass
    return n

'''
s=s.replace('def main():', add + 'def main():', 1)
open(p,'w').write(s)
PY
python3 -c "import sys;sys.path.insert(0,'/opt/mievegi');import process;print('import ok')"
rm -f /var/lib/mievegi/mirror.json
python3 /opt/mievegi/mirror.py >/dev/null 2>&1 || true
echo OK-HEADS
