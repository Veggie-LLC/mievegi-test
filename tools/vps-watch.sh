#!/bin/bash
# 見張り：カメラとサーバー自身の調子を10分ごとに見る
#  ・カメラが止まったら、そのお店に自動でメールする（直ったときも）。運営には3日直らないときだけ知らせる
#  ・お店へのメールは、送信用のパスワードを入れてから始まる：runuser -u mvapi -- python3 /opt/mievegi-api/watch.py mailpass
set -e
cat > /opt/mievegi-api/watch.py <<'PY'
# 見えベジの見張り：10分ごとに、カメラとサーバー自身の調子を見て、おかしければ運営にメールで知らせる
import os, re, sys, ssl, json, time, shutil, socket, sqlite3, smtplib, urllib.request
from email.message import EmailMessage
from email.utils import formataddr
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
# ---- お店への自動メール
SMTP = E('MW_SMTP', '/var/lib/mievegi-api/smtp.json'); DBF = E('MW_DB', '/var/lib/mievegi-api/mievegi.db'); ISS = E('MW_ISS', 'https://api.github.com/repos/Veggie-LLC/mievegi-test/issues?state=open&per_page=100')
def smtp(): x = smtplib.SMTP_SSL(E('MW_SMTPHOST', 'smtp.gmail.com'), 465, timeout=30, context=ssl.create_default_context()); return x
def mails():
    c = sqlite3.connect(DBF, timeout=20)
    try: return {i: (json.loads(d) or {}).get('mail') for i, d in c.execute("select id,data from doc where coll='ownerMail'")}
    finally: c.close()
def toshop(jobs):
    """[(宛先, 件名, 本文)] を送る。送れたものは True"""
    k = rd(SMTP); out = [False] * len(jobs)
    try:
        with smtp() as x:
            x.login(k['user'], k['pass'])
            for n, (to, sub, text) in enumerate(jobs):
                m = EmailMessage(); m['From'] = formataddr(('見えベジ', k['user'])); m['To'] = to; m['Subject'] = '【見えベジ】' + sub; m.set_content(text + '\n\n見えベジ（Veggie株式会社）\n※このメールは自動で送っています。')
                try: x.send_message(m); out[n] = True
                except smtplib.SMTPResponseException as e: print('shop NG', n, e.smtp_code, flush=True); x.rset()
                except smtplib.SMTPRecipientsRefused: print('shop NG', n, 'refused', flush=True); out[n] = None; x.rset()
        return out, ''
    except Exception as e: print('shop NG', type(e).__name__, flush=True); return out, 'お店への自動メールを送れません（送信用のパスワードを確かめてください）'
def shops(s, L, now):
    """止まった・直ったを、そのお店に1回だけ知らせる。運営に知らせる困りごとを返す"""
    if not rd(SMTP): return []
    if 'own' not in s:      # 始めるとき：前の仕組み（GitHub）が知らせた分を引き継ぎ、同じメールを2通送らない
        try: old = {re.sub(r'\s+', ' ', x['title']).strip(): ts(x['created_at']) for x in json.loads(urllib.request.urlopen(ISS, timeout=20).read()) if x['title'].startswith('【お店に通知済み】')}
        except Exception as e: print('own', type(e).__name__, flush=True); return []
        s['own'] = {c['id'] + '/' + str(c['n']): old[t] for c in L for t in ['【お店に通知済み】%s カメラ%d' % (re.sub(r'\s+', ' ', c['name']), c['n'])] if t in old}
    if not 8 <= datetime.fromtimestamp(now, JST).hour < 20: return []
    own, to, K = s['own'], mails(), lambda c: c['id'] + '/' + str(c['n']); stale = now - float((rd(CAM + '/data/live.json') or {}).get('updated') or 0) > 3600
    group = lambda cs: list({c['id']: [d for d in cs if d['id'] == c['id']] for c in cs}.values()); names = lambda cs: '・'.join('カメラ%d' % c['n'] if c['many'] > 1 else 'カメラ' for c in cs)
    stop = [c for c in L if c['last'] and c['open'] and WAIT < (now - c['last']) / 3600 < 96 and K(c) not in own and not (stale and c['src'][0] == 't')]
    back = [c for c in L if c['last'] and own.get(K(c)) and c['last'] > own[K(c)]]
    if len({c['id'] for c in stop}) >= max(5, len({c['id'] for c in L}) * .4): return ['たくさんのお店のカメラが同時に止まりました。お店ではなく通信やサーバーが原因と思われるので、お店へのメールは止めています']
    J = [('stop', g, ('%sから写真が届いていません' % names(g), '%s 様\n\nいつもお世話になっております。見えベジです。\n売場の%sから、%sを最後に写真が届いていません。\n\nお手すきのときに、カメラの電源プラグを抜いて、10秒ほど待って挿し直してください。\n写真が戻ったら、自動でお知らせします。お返事はいりません。\n\nお休みなどで電源を切っているときは、そのままで大丈夫です。\n挿し直しても直らないときだけ、このメールにお返事ください。' % (g[0]['name'], names(g), jd(max(c['last'] for c in g))))) for g in group(stop)]
    J += [('back', g, ('%sが直りました' % names(g), '%s 様\n\n見えベジです。\n%sから、また写真が届くようになりました。\nご対応ありがとうございました。' % (g[0]['name'], names(g)))) for g in group(back)]
    for k, g, _ in J:
        if k == 'back' and not to.get(g[0]['id']): [own.pop(K(c), None) for c in g]
    J = [j for j in J if to.get(j[1][0]['id'])]
    if not J: return []
    ok, why = toshop([(to[g[0]['id']], a, b) for _, g, (a, b) in J]); bad = [why] if why else []
    for (k, g, _), r in zip(J, ok):
        if r is None: bad.append('「%s」のメールアドレスに届きません。管理画面で送り先を直してください' % g[0]['name'])
        if r is not False:
            for c in g: own.pop(K(c), None) if k == 'back' else own.update({K(c): now})
        print('shop', k, g[0]['name'], r, flush=True)
    return bad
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
        if fresh and send('3日たっても直らないカメラ：' + label(fresh[0]) + ('' if len(fresh) < 2 else ' ほか%d台' % (len(fresh) - 1)), '\n\n'.join(line(c) + ('\nお店には自動でメール済みです。' if K(c) in s.get('own', {}) else '\n\n▼お店に送る文面（そのまま貼れます）\n' + ask(c)) for c in fresh)): s['cam'].update({K(c): now for c in fresh})
        if back and send('カメラが直りました：' + back[0][1] + ('' if len(back) < 2 else ' ほか%d台' % (len(back) - 1)), 'また写真が届くようになりました。\n\n' + '\n'.join('■ ' + b for _, b in back)):
            for k, _ in back: s['cam'].pop(k, None)
        w = x.strftime('%G-%V'); dead = [c for c in L if K(c) in s['cam'] and c['last']]
        if x.weekday() == 0 and x.hour >= 8 and s.get('week') != w and (not dead or send('今週のカメラ：止まったまま %d台' % len(dead), '\n\n'.join(map(line, dead)))): s['week'] = w
    try: shopbad = shops(s, L, now)
    except Exception as e: print('shops', type(e).__name__, e, flush=True); shopbad = ['お店への自動メールの仕組みでエラーが出ています']
    for b in [b for b in shopbad if 'アドレスに届きません' in b]: send('お店にメールが届きません', b)
    bad = selfcheck(now) + [b for b in shopbad if 'アドレスに届きません' not in b]      # 2回続けておかしいときだけ知らせる（一瞬の乱れで騒がない）
    for b in bad: s['sys'][re.sub(r'\d+', '', b)] = s['sys'].get(re.sub(r'\d+', '', b), 0) + 1
    new = [b for b in bad if s['sys'][re.sub(r'\d+', '', b)] == 2]
    if new and not send('【至急】サーバーに問題があります', '次の問題が起きています。\n\n' + '\n'.join('・' + b for b in new) + '\n\nClaudeに、このメールの内容を伝えてください。'):
        for b in new: s['sys'][re.sub(r'\d+', '', b)] = 1
    now_bad = {re.sub(r'\d+', '', b) for b in bad}; fixed = [k for k, v in s['sys'].items() if k not in now_bad and v >= 2]
    if fixed: send('サーバーの問題が直りました', '\n'.join('・' + k for k in fixed))
    s['sys'] = {k: v for k, v in s['sys'].items() if k in now_bad}; s['at'] = now
    open(ST + '.t', 'w').write(json.dumps(s, ensure_ascii=False)); os.replace(ST + '.t', ST)
    try: p = CAM + '/site/watch.json'; open(p + '.t', 'w').write(json.dumps({'at': int(now), 'shops': bool(rd(SMTP)) and 'own' in s})); os.chmod(p + '.t', 0o644); os.replace(p + '.t', p)      # 見張りが生きている印
    except OSError as e: print('beat', e)
    return dict(cams=len(L), fresh=[label(c) for c in fresh], back=[b for _, b in back], stopped=len(s['cam']), bad=bad)
if __name__ == '__main__':
    if 'mailpass' in sys.argv:      # 送信用のパスワードを入れる（画面には出ない）。送れるか確かめてから保存する
        import getpass
        u = 'info@veggiejapan.com'; p = re.sub(r'\s', '', getpass.getpass('Gmail app password (16): '))
        try:
            with smtp() as c: c.login(u, p)
        except smtplib.SMTPAuthenticationError: print('NG: password'); sys.exit(1)
        os.umask(0o077); open(SMTP + '.t', 'w').write(json.dumps({'user': u, 'pass': p})); os.replace(SMTP + '.t', SMTP)
        print('OK-MAIL' if toshop([(u, '自動メールの準備ができました', '見えベジです。\nカメラが止まったお店に、このアドレスから自動でメールを送ります。')])[0][0] else 'NG: send'); sys.exit()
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
