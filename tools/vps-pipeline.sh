#!/bin/bash
# 届いた写真 → 顔にモザイク → 公開用の latest.jpg を作る仕組み
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get install -y python3-opencv opencv-data
systemctl stop mievegi-process.timer 2>/dev/null || true

mkdir -p /opt/mievegi /var/www/mievegi/cam
cat > /opt/mievegi/process.py <<'PY'
#!/usr/bin/env python3
# /srv/cam/in に届いた写真を処理して /var/www/mievegi/cam/<カメラID>/latest.jpg に置く
import os, re, time, json, glob, fcntl, sys
import cv2
IN = '/srv/cam/in'
OUT = '/var/www/mievegi/cam'
CASC = [c for c in ['/usr/share/opencv4/haarcascades/haarcascade_frontalface_default.xml',
                    '/usr/share/opencv4/haarcascades/haarcascade_profileface.xml'] if os.path.exists(c)]
dets = [cv2.CascadeClassifier(c) for c in CASC]

def mosaic(img):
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

def main():
    lk = open('/tmp/mievegi-process.lock', 'w')
    try:
        fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return
    files = sorted(glob.glob(os.path.join(IN, '*.jpg')), key=os.path.getmtime)
    now = time.time()
    for f in files:
        if now - os.path.getmtime(f) < 5:
            continue  # 書き込み途中かもしれない
        m = re.match(r'IPC(\d+)-', os.path.basename(f))
        cam = m.group(1) if m else 'unknown'
        img = cv2.imread(f)
        if img is not None:
            faces = mosaic(img)
            d = os.path.join(OUT, cam)
            os.makedirs(d, exist_ok=True)
            tmp = os.path.join(d, 'tmp-%d.jpg' % os.getpid())
            cv2.imwrite(tmp, img, [cv2.IMWRITE_JPEG_QUALITY, 82])
            os.replace(tmp, os.path.join(d, 'latest.jpg'))
            info = {'camera': cam, 'updated': time.strftime('%Y-%m-%dT%H:%M:%S+09:00', time.localtime(os.path.getmtime(f))), 'faces': faces}
            with open(os.path.join(d, 'tmp-%d.json' % os.getpid()), 'w') as fp:
                json.dump(info, fp)
            os.replace(os.path.join(d, 'tmp-%d.json' % os.getpid()), os.path.join(d, 'status.json'))
        os.remove(f)  # 元の写真は残さない（人が写っている可能性があるため）

if __name__ == '__main__':
    main()
PY
chmod 755 /opt/mievegi/process.py

cat > /etc/systemd/system/mievegi-process.service <<'EOF'
[Unit]
Description=mievegi camera image processing
[Service]
Type=oneshot
ExecStart=/usr/bin/python3 /opt/mievegi/process.py
EOF
cat > /etc/systemd/system/mievegi-process.timer <<'EOF'
[Unit]
Description=run mievegi processing every 20s
[Timer]
OnBootSec=30
OnUnitActiveSec=20
AccuracySec=1
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now mievegi-process.timer

cat > /etc/nginx/sites-available/mievegi <<'EOF'
server {
  listen 80 default_server;
  listen [::]:80 default_server;
  server_name _;
  root /var/www/mievegi;
  location = / { return 200 "mievegi\n"; add_header Content-Type text/plain; }
  location /cam/ {
    add_header Access-Control-Allow-Origin * always;
    add_header Cache-Control "no-cache, max-age=0" always;
    autoindex off;
    try_files $uri =404;
  }
  location / { return 404; }
}
EOF
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/mievegi /etc/nginx/sites-enabled/mievegi
nginx -t && systemctl reload nginx
rm -f /var/www/html/*.jpg
/usr/bin/python3 /opt/mievegi/process.py
ls -la /var/www/mievegi/cam/*/ 2>/dev/null
cat /var/www/mievegi/cam/*/status.json 2>/dev/null; echo
echo OK-PIPE
