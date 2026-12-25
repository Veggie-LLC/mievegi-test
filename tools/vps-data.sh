#!/bin/bash
# お店の情報・地図・写真を、Firebase から自分のサーバーへ写す（Firebase は読むだけ。何も書き換えない）
#  ・カメラのあるお店：10分ごと → cam/data/live.json
#  ・公開中の直売所すべて：1日1回 → cam/data/map.json（地図）、cam/data/s/<お店>.json（お店のページ）
#  ・お店の写真：新しいものだけ → cam/data/ph/（元の写真は /opt/mievegi/data/orig に残す）
#  ・読めない日や、件数が急に減った日は、前の写しをそのまま使う
set -e
mkdir -p /opt/mievegi
cat > /opt/mievegi/data.py <<'PY'
import os, re, sys, json, gzip, glob, time, hashlib, urllib.request, urllib.parse
from datetime import datetime, timezone, timedelta
import cv2
JST = timezone(timedelta(hours=9)); E = os.environ.get
OUT = E('MV_DATA', '/var/www/mievegi/cam/data'); KEEP = E('MV_KEEP', '/opt/mievegi/data')
API = E('MV_API', 'https://firestore.googleapis.com/v1/'); STORE = E('MV_STORE', 'https://firebasestorage.googleapis.com/v0/b/veggielcc-production.appspot.com/o/')
IDS = E('MV_IDS', 'https://raw.githubusercontent.com/veggie-llc/mievegi-test/main/stores.js')
DB = 'projects/veggielcc-production/databases/(default)/documents'
MIN = int(E('MV_MIN', '1500'))
# 外に出す項目。登録した人の番号（ownerRef など）は出さない
FIELDS = ['name', 'nameKana', 'prefecture', 'city', 'otherCityAddress', 'postalCode', 'phoneNumber', 'category', 'description', 'url', 'location', 'businessHours', 'businessHours_byMonth',
          'isCashless', 'kindOfProduct', 'imageStoragePaths', 'realtimeview', 'cameras', 'updatedAt']
EXTRA = ['cameras/latest.jpg', 'images/users/Q2RyngLowKY2kHc3e2qPs5XcoH03/photoGallaryPosts/20210615104228_0.jpeg']   # 「本日は終了」の絵と、売場の見本
def get(u, body=None, n=60_000_000):
    r = urllib.request.Request(u, data=json.dumps(body).encode() if body is not None else None, headers={'Content-Type': 'application/json'} if body is not None else {})
    with urllib.request.urlopen(r, timeout=90) as f: return f.read(n)
def put(rel, obj):
    p = os.path.join(OUT, rel); b = json.dumps(obj, ensure_ascii=False, separators=(',', ':')).encode()
    if os.path.exists(p) and open(p, 'rb').read() == b: return
    open(p + '.t', 'wb').write(b); os.replace(p + '.t', p)
def s(f, k): return ((f.get(k) or {}).get('stringValue') or '').strip()
def num(x): x = x or {}; v = x.get('doubleValue', x.get('integerValue')); return float(v) if v is not None else None
def loc(f):
    x = f.get('location') or {}
    if 'geoPointValue' in x: g = x['geoPointValue']; a, b = g.get('latitude'), g.get('longitude')
    else: m = (x.get('mapValue') or {}).get('fields') or {}; a, b = num(m.get('latitude')), num(m.get('longitude'))
    return (a, b) if a and b and 20 < a < 46 and 122 < b < 154 else None
def clean(f):
    o = {k: f[k] for k in FIELDS if k in f and 'nullValue' not in f[k]}; o.pop('location', None); g = loc(f)
    if g: o['location'] = {'geoPointValue': {'latitude': g[0], 'longitude': g[1]}}
    return o
def ident(d): return d['name'].split('/')[-1]
def usable(f): return s(f, 'isPublic') == '公開' and s(f, 'name') not in ('', 'テスト')
def live():
    ids = re.findall(r'^\s*"([A-Za-z0-9]{15,40})"', get(IDS).decode(), re.M); base = set(ids)
    try: ids += list(json.load(open(E('MV_SITE', '/var/www/mievegi/cam/site/site.json')))['cams'])   # 運営が結びつけたカメラ
    except Exception as e: print('cams', e)
    ids = [i for i in dict.fromkeys(ids) if re.fullmatch('[A-Za-z0-9]{15,40}', i)]
    rows = json.loads(get(API + DB + ':batchGet', {'documents': [DB + '/directSales/' + i for i in ids]}))
    out = [{'found': {'name': r['found']['name'], 'fields': clean(r['found'].get('fields', {}))}} for r in rows if r.get('found')]
    # 管理画面で新しく追加したお店は Firebase には無いので、もとからあるお店だけで数える（追加が増えても止まらない）
    n = sum(ident(r['found']) in base for r in out)
    if n < max(1, len(base) * .8): raise RuntimeError('live %d/%d' % (n, len(base)))
    put('live.json', {'updated': int(time.time()), 'rows': out}); return len(out)
def everything():
    docs, tok = [], ''
    while True:
        j = json.loads(get(API + DB + '/directSales?pageSize=300' + ('&pageToken=' + urllib.parse.quote(tok, safe='') if tok else '')))
        docs += [d for d in j.get('documents', []) if d.get('fields')]; tok = j.get('nextPageToken')
        if not tok: break
    pub = [d for d in docs if usable(d['fields'])]
    try: before = json.load(open(os.path.join(OUT, 'status.json')))['stores']
    except Exception: before = 0
    if len(pub) < max(MIN, before * .9): raise RuntimeError('件数が少なすぎる %d（前回 %d）' % (len(pub), before))
    # まるごとの控え（外からは見えない）。7日分
    day = datetime.now(JST).strftime('%Y%m%d')
    with gzip.open(os.path.join(KEEP, 'raw-%s.json.gz' % day), 'wt') as g: json.dump(docs, g, ensure_ascii=False)
    for x in sorted(glob.glob(os.path.join(KEEP, 'raw-*.json.gz')))[:-7]: os.remove(x)
    have = set(); rows = []
    for d in pub:
        i, f = ident(d), d['fields']; have.add(i + '.json'); put('s/' + i + '.json', {'fields': clean(f)}); g = loc(f)
        if g: rows.append([i, s(f, 'name'), s(f, 'category'), s(f, 'prefecture'), s(f, 'city'), s(f, 'otherCityAddress'), round(g[0], 6), round(g[1], 6)])
    for x in os.listdir(os.path.join(OUT, 's')):
        if x not in have: os.remove(os.path.join(OUT, 's', x))
    put('map.json', rows)
    paths = list(dict.fromkeys(EXTRA + [v.get('stringValue', '') for d in pub for v in ((d['fields'].get('imageStoragePaths') or {}).get('arrayValue') or {}).get('values', [])])); paths = [p for p in paths if p]
    idx, bad = {}, []
    for p in paths:
        h = hashlib.sha1(p.encode()).hexdigest()[:14]; o = os.path.join(KEEP, 'orig', h); w = os.path.join(OUT, 'ph', h + '.jpg')
        try:
            if not os.path.exists(o):
                b = get(STORE + urllib.parse.quote(p, safe='') + '?alt=media'); open(o + '.t', 'wb').write(b); os.replace(o + '.t', o)
            if not os.path.exists(w):
                im = cv2.imread(o)
                if im is None: raise RuntimeError('絵として読めない')
                m = max(im.shape[:2])
                if m > 1800: im = cv2.resize(im, None, fx=1800 / m, fy=1800 / m, interpolation=cv2.INTER_AREA)
                cv2.imwrite(w + '.t.jpg', im, [cv2.IMWRITE_JPEG_QUALITY, 84, cv2.IMWRITE_JPEG_PROGRESSIVE, 1]); os.replace(w + '.t.jpg', w)
            idx[p] = h + '.jpg'
        except Exception as e: bad.append(h); print('photo', h, e)
    json.dump({hashlib.sha1(p.encode()).hexdigest()[:14]: p for p in paths}, open(os.path.join(KEEP, 'orig-names.json'), 'w'), ensure_ascii=False)
    put('ph/index.json', idx)
    st = {'updated': int(time.time()), 'all': len(docs), 'stores': len(pub), 'map': len(rows), 'photos': len(idx), 'photoErrors': len(bad)}; put('status.json', st); return st
for d in (OUT, OUT + '/s', OUT + '/ph', KEEP, KEEP + '/orig'): os.makedirs(d, exist_ok=True)
os.chmod(KEEP, 0o700)
if __name__ == '__main__':
    if 'once' in sys.argv: print('live', live()); print(everything()); sys.exit()
    done = datetime.now(JST).strftime('%Y%m%d') if os.path.exists(OUT + '/status.json') else ''; last = 0
    while True:
        t = datetime.now(JST); d = t.strftime('%Y%m%d')
        try:
            if time.time() - last > 590: last = time.time(); live()
        except Exception as e: print('live', e, flush=True)
        if d != done and t.hour >= 3:
            done = d
            try: print(everything(), flush=True)
            except Exception as e: print('all', e, flush=True)
        time.sleep(20)
PY
cat > /etc/systemd/system/mievegi-data.service <<'EOF'
[Unit]
Description=mievegi store data copy
After=network-online.target
[Service]
Environment=PYTHONUNBUFFERED=1
ExecStart=/usr/bin/python3 /opt/mievegi/data.py
Restart=always
RestartSec=30
Nice=15
[Install]
WantedBy=multi-user.target
EOF
cd /opt/mievegi && python3 -m py_compile data.py && python3 data.py once
systemctl daemon-reload && systemctl enable --now mievegi-data.service && systemctl restart mievegi-data.service
sleep 3; systemctl is-active mievegi-data.service mievegi-day.service mievegi-thumbs.service
du -sh /var/www/mievegi/cam/data /opt/mievegi/data; df -h / | tail -1
echo OK-DATA
