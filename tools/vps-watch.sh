#!/bin/bash
# 見張り：カメラとサーバー自身の調子を10分ごとに見て、おかしければ info@veggiejapan.com にメールで知らせる
set -e
cat > /opt/mievegi-api/watch.py <<'PY'
# 見えベジの見張り：10分ごとに、カメラとサーバー自身の調子を見て、おかしければ運営にメールで知らせる
import os, re, sys, ssl, json, time, shutil, socket, urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone, timedelta
from email.utils import parsedate_to_datetime
E = os.environ.get; JST = timezone(timedelta(hours=9)); CAM = E('MW_CAM', '/var/www/mievegi/cam'); ST = E('MW_STATE', '/var/lib/mievegi-api/watch.json')
MAIL = E('MW_MAIL', 'https://formsubmit.co/ajax/info@veggiejapan.com'); HOL = E('MW_HOL', 'https://holidays-jp.github.io/api/v1/date.json'); WAIT, MAXH = 3, 72
ADMIN = 'https://mievegi.com/admin.html' if E('MW_LAUNCHED') else 'https://veggie-llc.github.io/mievegi-test/admin.html'
def rd(p, d=None):
    try: return json.load(open(p))
    except (OSError, ValueError): return d
def val(x):
    if not x: return None
    if 'mapValue' in x: return {k: val(v) for k, v in x['mapValue'].get('fields', {}).items()}
    if 'arrayValue' in x: return [val(v) for v in x['arrayValue'].get('values', [])]
    return next(iter(x.values()))
def ts(s):
    try: return datetime.fromisoformat(re.sub(r'\.\d+', '', s).replace('Z', '+00:00')).timestamp()
    except Exception: return None
def head(u):
    for _ in range(2):
        try:
            with urllib.request.urlopen(urllib.request.Request(u, method='HEAD'), timeout=20) as r: return parsedate_to_datetime(r.headers['Last-Modified']).timestamp()
        except Exception: time.sleep(2)
    return None
def jd(t): x = datetime.fromtimestamp(t, JST); return '%d/%d %d:%02d' % (x.month, x.day, x.hour, x.minute)
def mn(s): m = re.fullmatch(r'(\d{1,2}):(\d\d)', s or ''); return int(m[1]) * 60 + int(m[2]) if m else None
def opened(bh, t, hol):
    """お店が開いて3時間以上たっていて、まだ閉まっていないか"""
    x = datetime.fromtimestamp(t, JST); d = 'publicHoliday' if x.strftime('%Y-%m-%d') in hol else ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'][x.weekday()]
    b = (bh or {}).get(d) or {}; h = b.get('dayHour') or {}; a, z = 540, 1020
    if b.get('inputType') == '3': return False
    if b.get('inputType') == '0' and mn(h.get('start')) is not None and mn(h.get('end')) is not None: a, z = mn((b.get('showCamera') or {}).get('start')) if mn((b.get('showCamera') or {}).get('start')) is not None else mn(h['start']), mn(h['end'])
    m = x.hour * 60 + x.minute; return a + WAIT * 60 <= m <= z
def cams(now, hol):
    live, site = rd(CAM + '/data/live.json', {'rows': []}), rd(CAM + '/site/site.json', {}); L = []
    have = {r['found']['name'].split('/')[-1] for r in live['rows']}; back = lambda v: {'mapValue': {'fields': {k: back(x) for k, x in v.items()}}} if isinstance(v, dict) else {'stringValue': str(v)}
    # 管理画面で追加した新しいお店（テスト店は除く）も見張る
    new = [{'found': {'name': a['id'], 'fields': {k: back(a[k]) for k in ('name', 'businessHours', 'realtimeview') if a.get(k)}}} for a in site.get('added', []) if a.get('id') not in have and a.get('id') != '2a9rnQ2yOG6uypxIOwax']
    for r in live['rows'] + new:
        i = r['found']['name'].split('/')[-1]; f = r['found']['fields']; own = [x.strip() for x in str((site.get('cams') or {}).get(i, '')).split(',') if x.strip()]; pc = [c for c in (val(f.get('cameras')) or []) if c and c.get('mac')]; rv = val(f.get('realtimeview')) or {}
        if own: src = [('own', n) for n in own]
        elif pc: src = [('t', c.get('lastSeen')) for c in pc]
        else: src = [('url', u.strip()) for u in (rv.get('imagePath'), rv.get('imagePath1'), rv.get('imagePath2')) if u and u.strip()]
        for n, s in enumerate(src): L.append(dict(id=i, name=(val(f.get('name')) or '').strip(), n=n + 1, many=len(src), src=s, open=opened((site.get('hours') or {}).get(i) or val(f.get('businessHours')), now, hol)))
    def when(c):
        k, v = c['src']; return ts(v) if k == 't' and v else ts((rd('%s/%s/status.json' % (CAM, v)) or {}).get('updated', '')) if k == 'own' else head(v) if k == 'url' else None
    with ThreadPoolExecutor(8) as p:
        for c, t in zip(L, p.map(when, L)): c['last'] = t
    return L
def selfcheck(now):
    bad = []; age = lambda p, k: now - float((rd(CAM + p) or {}).get(k) or 0)
    if age('/data/live.json', 'updated') > 3600: bad.append('お店の情報が1時間以上、新しくなっていません')
    j = datetime.fromtimestamp(now, JST); m = j.hour * 60 + j.minute; rest = 60 * (m - 1290 if m >= 1290 else m + 150 if m < 365 else 0)      # 夜（21時30分〜6時）は写真を取りに行かない
    if age('/aws/index.json', 'updated') > 2700 + rest: bad.append('SIMカメラの写真の受け取りが止まっています')
    if (rd(CAM + '/data/status.json') or {}).get('updated', 0) < now - 50 * 3600: bad.append('地図の情報が2日以上、新しくなっていません')
    u = shutil.disk_usage(E('MW_DISK', '/')); 
    if u.used / u.total > .85: bad.append('サーバーの空き容量が残り少なくなっています（%d%%使用）' % (u.used * 100 // u.total))
    x = datetime.fromtimestamp(now, JST)
    if 19 <= x.hour < 22 and (rd(CAM + '/day/index.json') or {}).get('date') != x.strftime('%Y%m%d'): bad.append('今日の「早送り」ができていません')
    try:
        if E('MW_API', '1') == '1': urllib.request.urlopen('http://127.0.0.1:8787/api/health', timeout=10).read()
    except Exception: bad.append('お店の方の編集と、申し込みの受け付けが止まっています')
    try:
        if E('MW_CERT', '1') == '1':
            with ssl.create_default_context().wrap_socket(socket.create_connection(('cam.mievegi.com', 443), 15), server_hostname='cam.mievegi.com') as s: d = (ssl.cert_time_to_seconds(s.getpeercert()['notAfter']) - now) / 86400
            if d < 14: bad.append('安全な通信の証明書の期限が、あと%d日です' % d)
    except Exception: bad.append('外から cam.mievegi.com を開けません')
    return bad
def send(sub, text):
    try:
        r = urllib.request.Request(MAIL, json.dumps({'_subject': '【見えベジ】' + sub, '_template': 'box', '_captcha': 'false', 'お知らせ': text + '\n\n管理画面（カメラの稼働）\n' + ADMIN + '\n\n※見えベジが自動で送っています。'}, ensure_ascii=False).encode(),
            {'Content-Type': 'application/json', 'Accept': 'application/json', 'Origin': 'https://mievegi.com', 'Referer': 'https://mievegi.com/', 'User-Agent': 'Mozilla/5.0'})
        j = json.loads(urllib.request.urlopen(r, timeout=30).read()); ok = str(j.get('success')).lower() == 'true'; print('mail', sub, ok, '' if ok else j.get('message'), flush=True); return ok
    except Exception as e: print('mail NG', sub, type(e).__name__, e, flush=True); return False
def ask(c): return 'いつもお世話になっております。見えベジです。\n売場の%sから、%sを最後に写真が届いていません。\nお手すきのときに、カメラの電源プラグを抜いて、10秒ほど待って挿し直していただけますでしょうか。\n終わりましたら、「挿しました」とだけお返事ください。写真が届いたか、こちらで確認します。\nお手数をおかけしますが、よろしくお願いいたします。' % ('カメラ%d' % c['n'] if c['many'] > 1 else 'カメラ', jd(c['last']))
def label(c): return c['name'] + (' カメラ%d' % c['n'] if c['many'] > 1 else '')
def once(now=None, first=False):
    now = now or time.time(); s = rd(ST, {}) or {}; s.setdefault('cam', {}); s.setdefault('sys', {}); x = datetime.fromtimestamp(now, JST)
    if now - s.get('holAt', 0) > 7 * 86400:
        try: s['hol'] = list(json.loads(urllib.request.urlopen(HOL, timeout=20).read())); s['holAt'] = now
        except Exception as e: print('hol', e)
    L = cams(now, set(s.get('hol', []))); K = lambda c: c['id'] + '/' + str(c['n']); fresh, back = [], []
    for c in L:
        if not c['last']: continue
        a = (now - c['last']) / 3600; k = K(c)
        if a < WAIT:
            if k in s['cam']: back.append((k, label(c)))
        elif k not in s['cam'] and a > MAXH: fresh.append(c)      # お店には notify-owner.mjs が自動でメールする。運営に知らせるのは3日直らないときだけ
    down = set(s['cam']) | {K(c) for c in fresh}      # 夜は写真が止まるので、時刻ではなく「止まったカメラかどうか」で数える
    oth = {c['id']: sum(1 for d in L if d['id'] == c['id'] and d['last'] and K(d) not in down) for c in L}
    line = lambda c: '■ %s\n最後の写真：%s\nお客さんには：%s' % (label(c), jd(c['last']), 'ほかのカメラの売場が見えています' if oth[c['id']] else '売場がまったく見えません')
    if first:      # 始めたとき：今止まっているカメラを1通にまとめる
        if send('カメラの見張りを始めました', '10分ごとに、カメラとサーバーの調子を見ます。\n\n今止まっているカメラ：%d台\n\n%s' % (len(fresh), '\n\n'.join(map(line, fresh)) or 'ありません')): s['cam'].update({K(c): now for c in fresh})
    else:
        if fresh and send('3日たっても直らないカメラ：' + label(fresh[0]) + ('' if len(fresh) < 2 else ' ほか%d台' % (len(fresh) - 1)), '\n\n'.join(line(c) + '\n\n▼お店に送る文面（そのまま貼れます）\n' + ask(c) for c in fresh)): s['cam'].update({K(c): now for c in fresh})
        if back and send('カメラが直りました：' + back[0][1] + ('' if len(back) < 2 else ' ほか%d台' % (len(back) - 1)), 'また写真が届くようになりました。\n\n' + '\n'.join('■ ' + b for _, b in back)):
            for k, _ in back: s['cam'].pop(k, None)
        w = x.strftime('%G-%V'); dead = [c for c in L if K(c) in s['cam'] and c['last']]
        if x.weekday() == 0 and x.hour >= 8 and s.get('week') != w and (not dead or send('今週のカメラ：止まったまま %d台' % len(dead), '\n\n'.join(map(line, dead)))): s['week'] = w
    bad = selfcheck(now)      # 2回続けておかしいときだけ知らせる（一瞬の乱れで騒がない）
    for b in bad: s['sys'][re.sub(r'\d+', '', b)] = s['sys'].get(re.sub(r'\d+', '', b), 0) + 1
    new = [b for b in bad if s['sys'][re.sub(r'\d+', '', b)] == 2]
    if new and not send('【至急】サーバーに問題があります', '次の問題が起きています。\n\n' + '\n'.join('・' + b for b in new) + '\n\nClaudeに、このメールの内容を伝えてください。'):
        for b in new: s['sys'][re.sub(r'\d+', '', b)] = 1
    now_bad = {re.sub(r'\d+', '', b) for b in bad}; fixed = [k for k, v in s['sys'].items() if k not in now_bad and v >= 2]
    if fixed: send('サーバーの問題が直りました', '\n'.join('・' + k for k in fixed))
    s['sys'] = {k: v for k, v in s['sys'].items() if k in now_bad}; s['at'] = now
    open(ST + '.t', 'w').write(json.dumps(s, ensure_ascii=False)); os.replace(ST + '.t', ST)
    try: p = CAM + '/site/watch.json'; open(p + '.t', 'w').write(json.dumps({'at': int(now)})); os.chmod(p + '.t', 0o644); os.replace(p + '.t', p)      # 見張りが生きている印
    except OSError as e: print('beat', e)
    return dict(cams=len(L), fresh=[label(c) for c in fresh], back=[b for _, b in back], stopped=len(s['cam']), bad=bad)
if __name__ == '__main__':
    if 'once' in sys.argv: print(once(first=not os.path.exists(ST))); sys.exit()
    while True:
        try: once()
        except Exception as e: print('err', type(e).__name__, e, flush=True)
        time.sleep(600)
PY
chmod 644 /opt/mievegi-api/watch.py
cat > /etc/systemd/system/mievegi-watch.service <<'EOF'
[Unit]
Description=mievegi watch
After=network-online.target mievegi-api.service
[Service]
User=mvapi
Environment=PYTHONUNBUFFERED=1
ExecStart=/usr/bin/python3 /opt/mievegi-api/watch.py
Restart=always
RestartSec=60
Nice=15
MemoryMax=200M
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ReadWritePaths=/var/lib/mievegi-api /var/www/mievegi/cam/site
[Install]
WantedBy=multi-user.target
EOF
cd / && runuser -u mvapi -- python3 /opt/mievegi-api/watch.py once
systemctl daemon-reload && systemctl enable --now mievegi-watch.service && systemctl restart mievegi-watch.service
echo OK-WATCH
