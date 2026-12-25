#!/bin/bash
# 一覧をサクサク表示するための「小さい写真」を作る
#  ・公開フォルダの latest.jpg（2592×1944・約500KB）から、横720pxの latest_s.jpg（約40KB）を作る
#  ・5秒ごとに見て、latest.jpg が新しくなったら作り直す（今あるモザイク処理には手を入れない）
#  ・作った場所の一覧を /var/www/mievegi/cam/thumbs.json に書く（サイトはこれがあるカメラだけ小さい写真を使う）
#  ・実行：curl -fso t.sh --proto-default https raw.githubusercontent.com/veggie-llc/mievegi-test/main/tools/vps-thumbs.sh ; bash t.sh
set -e
mkdir -p /opt/mievegi
cat > /opt/mievegi/thumbs.py <<'PY'
import os, time, json, cv2
ROOT = '/var/www/mievegi/cam'
W, Q = 1080, 74
def conf():
    # 大きさと画質は day.json の thumb で変えられる（早送りの仕組みが10分ごとに取り寄せる）
    global W, Q
    try:
        t = json.load(open('/opt/mievegi/day.json')).get('thumb', {}); w, q = int(t.get('w', W)), int(t.get('q', Q))
        if 480 <= w <= 1600 and 55 <= q <= 88: W, Q = w, q
    except Exception: pass
def once():
    conf(); dirs = []
    for d, _, files in os.walk(ROOT):
        if 'latest.jpg' not in files: continue
        src, dst = os.path.join(d, 'latest.jpg'), os.path.join(d, 'latest_s.jpg')
        try:
            if not os.path.exists(dst) or os.path.getmtime(dst) < os.path.getmtime(src):
                img = cv2.imread(src)
                if img is None: continue
                h, w = img.shape[:2]
                if w > W: img = cv2.resize(img, (W, round(h * W / w)), interpolation=cv2.INTER_AREA)
                tmp = dst + '.tmp.jpg'
                cv2.imwrite(tmp, img, [cv2.IMWRITE_JPEG_QUALITY, Q, cv2.IMWRITE_JPEG_PROGRESSIVE, 1])
                os.replace(tmp, dst)
            dirs.append(os.path.relpath(d, ROOT))
        except Exception as e:
            print('skip', d, e)
    tmp = os.path.join(ROOT, 'thumbs.tmp')
    with open(tmp, 'w') as fp: json.dump({'dirs': sorted(dirs), 'updated': int(time.time())}, fp)
    os.replace(tmp, os.path.join(ROOT, 'thumbs.json'))
    return dirs
if __name__ == '__main__':
    import sys
    if len(sys.argv) > 1: print(len(once())); sys.exit()
    while True:
        try: once()
        except Exception as e: print('err', e)
        time.sleep(5)
PY
cd /opt/mievegi && python3 thumbs.py once
cat > /etc/systemd/system/mievegi-thumbs.service <<'EOF'
[Unit]
Description=mievegi small images for the list
After=network.target
[Service]
ExecStart=/usr/bin/python3 /opt/mievegi/thumbs.py
Restart=always
Nice=10
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now mievegi-thumbs.service
systemctl restart mievegi-thumbs.service
sleep 2
systemctl is-active mievegi-thumbs.service
head -c 300 /var/www/mievegi/cam/thumbs.json; echo
f=$(find /var/www/mievegi/cam -name latest_s.jpg | head -1); ls -la "$f" "$(dirname "$f")/latest.jpg"
echo OK-THUMBS
