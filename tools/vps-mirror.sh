#!/bin/bash
# ラプラス（AWS）のカメラ写真を取りに行き、顔にモザイクをかけて cam.mievegi.com/cam/aws/ に置く
set -e
mkdir -p /var/lib/mievegi /var/www/mievegi/cam/aws
cat > /opt/mievegi/mirror.py <<'PY'
#!/usr/bin/env python3
import os, re, sys, json, time, fcntl, urllib.request, urllib.parse, email.utils
sys.path.insert(0, '/opt/mievegi')
import cv2, numpy as np
from process import mosaic
HOST = 'https://agricam-dev.s3.ap-northeast-1.amazonaws.com/'
OUT = '/var/www/mievegi/cam/aws'
STATE = '/var/lib/mievegi/mirror.json'
STORES_JS = 'https://veggie-llc.github.io/mievegi-test/stores.js'
FS = 'https://firestore.googleapis.com/v1/projects/veggielcc-production/databases/(default)/documents'
UA = {'User-Agent': 'mievegi-mirror/1.0'}

def get(url, data=None, headers=None, timeout=20):
    h = dict(UA); h.update(headers or {})
    req = urllib.request.Request(url, data=data, headers=h)
    return urllib.request.urlopen(req, timeout=timeout)

def refresh_list(st):
    js = get(STORES_JS + '?t=%d' % time.time()).read().decode('utf-8')
    ids = re.findall(r'"([A-Za-z0-9]{15,40})"', js)
    urls = set()
    for i in range(0, len(ids), 50):
        body = json.dumps({'documents': ['projects/veggielcc-production/databases/(default)/documents/directSales/' + x for x in ids[i:i+50]]}).encode()
        res = json.loads(get(FS + ':batchGet', body, {'Content-Type': 'application/json'}).read())
        for r in res:
            f = (r.get('found') or {}).get('fields') or {}
            rv = ((f.get('realtimeview') or {}).get('mapValue') or {}).get('fields') or {}
            for k in ('imagePath', 'imagePath1', 'imagePath2'):
                u = ((rv.get(k) or {}).get('stringValue') or '').strip()
                if u.startswith(HOST):
                    urls.add(u.split('?')[0])
    st['urls'] = sorted(urls); st['listed'] = time.time()

def main():
    lk = open('/tmp/mievegi-mirror.lock', 'w')
    try: fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError: return
    try: st = json.load(open(STATE))
    except Exception: st = {}
    if time.time() - st.get('listed', 0) > 600 or not st.get('urls'):
        try: refresh_list(st)
        except Exception as e: print('list failed', e)
    lm = st.setdefault('lm', {})
    done = []
    for u in st.get('urls', []):
        rest = u[len(HOST):]
        folder = urllib.parse.unquote(rest.rsplit('/', 1)[0])
        if '..' in folder or folder.startswith('/'): continue
        d = os.path.join(OUT, folder)
        try:
            h = {'If-Modified-Since': lm[u]} if u in lm and os.path.exists(os.path.join(d, 'latest.jpg')) else {}
            r = get(u, headers=h)
            raw = r.read(); mod = r.headers.get('Last-Modified') or email.utils.formatdate(usegmt=True)
            img = cv2.imdecode(np.frombuffer(raw, np.uint8), cv2.IMREAD_COLOR)
            if img is None: continue
            faces = mosaic(img)
            os.makedirs(d, exist_ok=True)
            tmp = os.path.join(d, 'tmp-%d.jpg' % os.getpid())
            cv2.imwrite(tmp, img, [cv2.IMWRITE_JPEG_QUALITY, 82]); os.replace(tmp, os.path.join(d, 'latest.jpg'))
            t = email.utils.parsedate_to_datetime(mod).astimezone()
            with open(tmp + '.json', 'w') as fp: json.dump({'source': 'aws', 'updated': t.isoformat(timespec='seconds'), 'faces': faces}, fp)
            os.replace(tmp + '.json', os.path.join(d, 'status.json'))
            lm[u] = mod
        except urllib.error.HTTPError as e:
            if e.code != 304: print('fail', u, e.code)
        except Exception as e:
            print('fail', u, e)
        if os.path.exists(os.path.join(d, 'latest.jpg')): done.append(rest.rsplit('/', 1)[0])
    with open(os.path.join(OUT, 'index.tmp'), 'w') as fp: json.dump({'folders': done, 'updated': int(time.time())}, fp)
    os.replace(os.path.join(OUT, 'index.tmp'), os.path.join(OUT, 'index.json'))
    with open(STATE + '.tmp', 'w') as fp: json.dump(st, fp)
    os.replace(STATE + '.tmp', STATE)

if __name__ == '__main__':
    main()
PY
chmod 755 /opt/mievegi/mirror.py
cat > /etc/systemd/system/mievegi-mirror.service <<'X'
[Unit]
Description=mievegi mirror of LAplust camera images with face mosaic
[Service]
Type=oneshot
ExecStart=/usr/bin/python3 /opt/mievegi/mirror.py
X
cat > /etc/systemd/system/mievegi-mirror.timer <<'X'
[Unit]
Description=run mievegi mirror every 120s
[Timer]
OnBootSec=40
OnUnitActiveSec=120
AccuracySec=5
[Install]
WantedBy=timers.target
X
systemctl daemon-reload
systemctl enable --now mievegi-mirror.timer
/usr/bin/python3 /opt/mievegi/mirror.py
ls /var/www/mievegi/cam/aws | head -30
head -c 400 /var/www/mievegi/cam/aws/index.json; echo
echo OK-MIRROR
