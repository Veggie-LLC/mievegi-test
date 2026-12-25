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
#!/bin/bash
# 「今日の売場、早送り」を自動で作る（＋見えベジ＋の重い写真を小さくする）
#  ・決めたお店だけ、公開中の写真（モザイク後の latest.jpg）を10分ごとに当日分だけ控える
#  ・17:40から30分ごとに、約10秒の動画にまとめる → /var/www/mievegi/cam/day/
#  ・翌朝5時に、控えた写真も動画も消す
set -e
command -v ffmpeg >/dev/null || (apt-get update -qq && apt-get install -y -qq ffmpeg)
mkdir -p /opt/mievegi
cat > /opt/mievegi/day.py <<'PY'
import os, re, sys, time, json, shutil, subprocess, glob, urllib.request
from datetime import datetime, timezone, timedelta
import cv2, numpy as np
JST = timezone(timedelta(hours=9))
ROOT = os.environ.get('MV_ROOT', '/var/www/mievegi/cam')
WORK = os.environ.get('MV_WORK', '/opt/mievegi/day')     # 控え（外からは見えない場所）
OUT = os.path.join(ROOT, 'day')
SIZE, CRF, TW, TQ = (1200, 900), 25, 1080, 74; START, END = 6, 19
PLUS = ['5041b972face', '5041b97e44bb', '5041B977776D']
# お店の一覧は day.json（GitHub）から10分ごとに読む。on のお店だけ記録する。読めないときは前回の内容を使う
CONF = os.environ.get('MV_SHOPS', '/opt/mievegi/day.json'); CONF_URL = 'https://raw.githubusercontent.com/veggie-llc/mievegi-test/main/day.json'
SHOPS = []
def ok(s):
    c = s.get('crop', [0, 0, 1]); d = s.get('dir', '')
    return bool(re.fullmatch(r'[a-z0-9]{2,30}', s.get('key', '')) and re.fullmatch(r'[A-Za-z0-9]{15,40}', s.get('id', '')) and '..' not in d and not d.startswith('/') and (d or s.get('plus') in PLUS)
        and len(c) == 3 and all(isinstance(v, (int, float)) and 0 <= v <= 1 for v in c) and c[2] >= .2 and c[0] + c[2] <= 1.001 and c[1] + c[2] <= 1.001)
def conf(net=True):
    global SHOPS, SIZE, CRF, TW, TQ
    if net:
        try:
            b = urllib.request.urlopen(CONF_URL, timeout=20).read(200000); json.loads(b)['shops']
            open(CONF + '.tmp', 'wb').write(b); os.replace(CONF + '.tmp', CONF)
        except Exception as e: print('conf', e)
    try:
        c = json.load(open(CONF)); SHOPS = [s for s in c['shops'] if s.get('on') and ok(s)]
        v, h = c.get('video', {}), c.get('thumb', {}); w = int(v.get('w', 1200)); q = int(v.get('crf', 25))
        if 640 <= w <= 1440: SIZE = (w // 8 * 8, w // 8 * 6)
        if 20 <= q <= 32: CRF = q
        if 480 <= int(h.get('w', 1080)) <= 1600: TW = int(h.get('w', 1080))
        if 55 <= int(h.get('q', 74)) <= 88: TQ = int(h.get('q', 74))
    except Exception as e: print('conf', e); return      # 一覧が読めないときは何も消さない
    # 止めたお店の控えと動画は、その場で消す
    keys = {s['key'] for s in SHOPS}
    for x in glob.glob(os.path.join(WORK, '2*', '*')):
        if os.path.basename(x) not in keys: shutil.rmtree(x, ignore_errors=True)
    f = os.path.join(OUT, 'index.json')
    if os.path.exists(f):
        j = json.load(open(f)); gone = [i['key'] for i in j['items'] if i['key'] not in keys]
        if gone:
            j['items'] = [i for i in j['items'] if i['key'] in keys]; json.dump(j, open(f + '.t', 'w'), ensure_ascii=False); os.replace(f + '.t', f)
            for g in gone:
                for e in ('.mp4', '.jpg'):
                    if os.path.exists(os.path.join(OUT, g + e)): os.remove(os.path.join(OUT, g + e))
    json.dump([x['id'] for x in SHOPS], open(os.path.join(ROOT, 'day-shops.json'), 'w'))   # サイトの「写真の扱い」の説明に使う
def now(): return datetime.now(JST)
def small(im): return cv2.GaussianBlur(cv2.cvtColor(cv2.resize(im, (240, 180), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2GRAY), (0, 0), 1.6)
def grab():
    t = now(); d = t.strftime('%Y%m%d')
    if not (START <= t.hour < END): return
    for s in SHOPS:
        if s.get('plus'): continue
        src = os.path.join(ROOT, s['dir'], 'latest.jpg')
        try:
            mt = datetime.fromtimestamp(os.path.getmtime(src), JST)
            if (t - mt).total_seconds() > 1800: continue            # 止まっている写真は使わない
            f = os.path.join(WORK, d, s['key'], mt.strftime('%H%M') + '.jpg')
            if os.path.exists(f): continue
            im = cv2.imread(src)
            if im is None: continue
            os.makedirs(os.path.dirname(f), exist_ok=True)
            cv2.imwrite(f, cv2.resize(im, (2016, 1512), interpolation=cv2.INTER_AREA), [cv2.IMWRITE_JPEG_QUALITY, 86])
        except Exception as e: print('grab', s['key'], e)
def shelf(im, c):
    # 棚のところだけ（通路に立つ人や床が入らないように）。c=[左,上,大きさ]
    h, w = im.shape[:2]; x, y, k = c; cw = min(w, k * h * 4 / 3); cx = min(max((x + k / 2) * w, cw / 2), w - cw / 2)   # 横長の写真でも縦横の比を変えない
    im = im[int(y * h):int((y + k) * h), int(cx - cw / 2):int(cx + cw / 2)]
    return cv2.resize(im, SIZE, interpolation=cv2.INTER_CUBIC)
def pick(files, crop):
    """暗い写真・急に別物になった写真・一瞬だけ何か（人）が大きく写った写真を外す"""
    A = []
    for f in files:
        i = cv2.imread(f)
        if i is not None: A.append((f, shelf(i, crop)))
    A = [(f, i, small(i)) for f, i in A]; A = [a for a in A if a[2].mean() > 38]
    if len(A) < 6: return []
    med = np.median(np.stack([a[2] for a in A]), 0)
    A = [a for a in A if np.abs(a[2] - med).mean() < 42]
    keep = []
    for k, a in enumerate(A):
        nb = [A[j][2] for j in range(max(0, k - 2), min(len(A), k + 3)) if j != k]
        # 前後のどの写真とも違う部分＝その時だけ写ったもの
        g = a[2] - a[2].mean(); lone = np.min(np.stack([np.abs(g - (n - n.mean())) for n in nb]), 0) > 26
        lone = cv2.morphologyEx(lone.astype('uint8'), cv2.MORPH_OPEN, np.ones((5, 5), 'uint8'))
        n, _, st, _ = cv2.connectedComponentsWithStats(lone); big = st[1:, 4].max() if n > 1 else 0
        if big / lone.size < .006: keep.append(a)
        elif '-v' in sys.argv: print('外す', os.path.basename(a[0]), round(big / lone.size, 4))
    return keep
def build():
    d = now().strftime('%Y%m%d'); items = []; os.makedirs(OUT, exist_ok=True)
    for s in SHOPS:
        fs = sorted(glob.glob(os.path.join(WORK, d, s['key'], '*.jpg'))); K = pick(fs, s.get('crop', [0, 0, 1]))
        if len(K) < 10: print(s['key'], '枚数不足', len(K)); continue
        # 色を少しはっきりさせる（全部の写真に同じ直し方をする）
        lo, hi = np.percentile(np.stack([k[1][::12, ::12] for k in K]), [1, 98.5]); lut = np.clip((np.arange(256) - lo) / max(60, hi - lo) * 248, 0, 255).astype('uint8')
        for k in K: cv2.LUT(k[1], lut, k[1])
        T = [os.path.basename(k[0])[:4] for k in K]; fps = 24; per = max(3, round(fps * 9.0 / (len(K) - 1)))
        mp4 = os.path.join(OUT, s['key'] + '.mp4'); tmp = mp4 + '.tmp.mp4'
        p = subprocess.Popen(['ffmpeg', '-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt', 'bgr24', '-s', '%dx%d' % SIZE, '-r', str(fps), '-i', '-', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', str(CRF), '-pix_fmt', 'yuv420p', '-movflags', '+faststart', tmp], stdin=subprocess.PIPE)
        for i in range(len(K)):
            nx = K[i + 1][1] if i + 1 < len(K) else None
            for q in range(per if nx is not None else fps):
                a = max(0, (q / per - .4) / .6) if nx is not None else 0
                p.stdin.write((cv2.addWeighted(K[i][1], 1 - a, nx, a, 0) if a > 0 else K[i][1]).tobytes())
        p.stdin.close()
        if p.wait(): print('ffmpeg失敗', s['key']); continue
        os.replace(tmp, mp4); cv2.imwrite(mp4[:-4] + '.jpg', K[0][1], [cv2.IMWRITE_JPEG_QUALITY, 76])
        items.append(dict(key=s['key'], id=s['id'], name=s['name'], video=s['key'] + '.mp4', poster=s['key'] + '.jpg', times=T, step=per / fps, size=os.path.getsize(mp4)))
        print(s['key'], len(fs), '枚中', len(K), '枚', os.path.getsize(mp4) // 1024, 'KB')
    t = os.path.join(OUT, 'index.tmp'); json.dump(dict(date=d, items=items), open(t, 'w'), ensure_ascii=False); os.replace(t, os.path.join(OUT, 'index.json'))
def clean():
    d = now().strftime('%Y%m%d')
    for x in glob.glob(os.path.join(WORK, '2*')):
        if os.path.basename(x) != d: shutil.rmtree(x, ignore_errors=True)
    try: old = json.load(open(os.path.join(OUT, 'index.json'))).get('date') != d
    except Exception: old = False
    if old: shutil.rmtree(OUT, ignore_errors=True)
def someone(raw, im, c):
    # 棚のまわり（頭が写る少し上まで）で頭を隠した＝人がいる写真。早送りには使わない
    h, w = im.shape[:2]; x, y, k = c; cw = min(w, k * h * 4 / 3); cx = min(max((x + k / 2) * w, cw / 2), w - cw / 2); y0, y1, x0, x1 = int(max(0, y - .25) * h), int((y + k) * h), int(cx - cw / 2), int(cx + cw / 2)
    return bool((raw[y0:y1, x0:x1] != im[y0:y1, x0:x1]).any())
def plus():
    """見えベジ＋の写真（約2.7MB）を小さくして置く。通信を抑えるため10分に1回、昼だけ"""
    if not 6 <= now().hour < 20: return
    sys.path.insert(0, '/opt/mievegi')
    from process import mosaic          # ほかの店と同じ、顔と頭のモザイク
    import heads                        # 頭の検出が使えないときは、ここで止めて写真を出さない
    o = os.path.join(ROOT, 'plus'); os.makedirs(o, exist_ok=True); info = {}
    for m in PLUS:
        try:
            u = 'https://firebasestorage.googleapis.com/v0/b/veggielcc-production.appspot.com/o/cameras%2F' + m + '%2Flatest.png'
            meta = json.load(urllib.request.urlopen(u, timeout=20)); 
            f = os.path.join(o, m + '.jpg'); up = datetime.fromisoformat(meta['updated'].replace('Z', '+00:00')).timestamp()
            if os.path.exists(f) and os.path.getmtime(f) >= up: info[m] = meta['updated']; continue
            im = cv2.imdecode(np.frombuffer(urllib.request.urlopen(u + '?alt=media', timeout=60).read(), 'uint8'), 1); h, w = im.shape[:2]
            # 顔検出は4:3でないと動かないので、下に黒を足して4:3にしてからかける
            hh = max(h, (w * 3 + 3) // 4); im = cv2.copyMakeBorder(im, 0, hh - h, 0, 0, cv2.BORDER_CONSTANT); raw = im.copy(); print('plus', m, '隠した数', mosaic(im), heads.mosaic_heads(im, '/opt/mievegi/pose.onnx'), flush=True); im = im[:h].copy()
            for s in SHOPS:      # 早送りの控え
                lt = datetime.fromtimestamp(up, JST)
                if s.get('plus') == m and START <= now().hour < END and lt.date() == now().date() and not someone(raw[:h], im, s.get('crop', [0, 0, 1])):
                    q = os.path.join(WORK, lt.strftime('%Y%m%d'), s['key'], lt.strftime('%H%M') + '.jpg'); os.makedirs(os.path.dirname(q), exist_ok=True)
                    cv2.imwrite(q, cv2.resize(im, (1600, round(1600 * h / w)), interpolation=cv2.INTER_AREA), [cv2.IMWRITE_JPEG_QUALITY, 86])
            cv2.imwrite(f + '.tmp.jpg', cv2.resize(im, (TW, round(h * TW / w)), interpolation=cv2.INTER_AREA), [cv2.IMWRITE_JPEG_QUALITY, TQ]); os.replace(f + '.tmp.jpg', f); os.utime(f, (up, up)); info[m] = meta['updated']
        except Exception as e: print('plus', m, e); info.pop(m, None)
    t = os.path.join(o, 'index.tmp'); json.dump(dict(info, mosaic=1), open(t, 'w')); os.replace(t, os.path.join(o, 'index.json'))
if __name__ == '__main__':
    if 'build' in sys.argv: conf(False); build(); sys.exit()
    if 'plus' in sys.argv: conf(False); plus(); sys.exit()
    last_g = last_p = 0; last_b = ''
    while True:
        try:
            t = now()
            if t.hour == 5: clean()
            if time.time() - last_g > 590: last_g = time.time(); conf(); grab()
            if time.time() - last_p > 590: last_p = time.time(); subprocess.run([sys.executable, os.path.abspath(__file__), 'plus'], timeout=400)   # モザイクはメモリを使うので、その都度別に動かして終わらせる
            slot = '%02d%d' % (t.hour, t.minute // 30)
            if (t.hour, t.minute) >= (17, 40) and t.hour < 20 and slot != last_b: last_b = slot; build()
        except Exception as e: print('err', e, flush=True)
        time.sleep(20)
PY
rm -f /opt/mievegi/day-shops.json
cat > /etc/systemd/system/mievegi-day.service <<'EOF'
[Unit]
Description=mievegi one-day time lapse
After=network.target
[Service]
Environment=PYTHONUNBUFFERED=1
ExecStart=/usr/bin/python3 /opt/mievegi/day.py
Restart=always
Nice=15
[Install]
WantedBy=multi-user.target
EOF
rm -f /var/www/mievegi/cam/plus/* ; rm -rf /opt/mievegi/day/2*/adachi /opt/mievegi/day/2*/yamazaki
cd /opt/mievegi && python3 -m py_compile day.py && timeout 200 python3 day.py plus; ls -la /var/www/mievegi/cam/plus
systemctl daemon-reload && systemctl enable --now mievegi-day.service && systemctl restart mievegi-day.service
sleep 15; systemctl is-active mievegi-day.service; find /opt/mievegi/day -name '*.jpg' 2>/dev/null | head; df -h / | tail -1
echo OK-DAY
