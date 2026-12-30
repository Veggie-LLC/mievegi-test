#!/bin/bash
# 店主さんの編集・申し込み・報告・見られた回数を、自分のサーバーに保存する（Firebase の代わり）
#  ・専用の利用者 mvapi で動かす（ほかのファイルには書けない）。外からは nginx の /api/ だけを通す
#  ・毎日4時に控えを取り、14日分残す
set -e
id mvapi >/dev/null 2>&1 || useradd -r -M -s /usr/sbin/nologin mvapi
mkdir -p /opt/mievegi-api /opt/mievegi-views; install -d -o mvapi -g mvapi -m 700 /var/lib/mievegi-api; install -d -o mvapi -g mvapi -m 755 /var/www/mievegi/cam/site
cat > /opt/mievegi-api/api.py <<'PY'
# 見えベジの保存係：店主さんの編集・申し込み・カメラの報告・見られた回数を、このサーバーに保存する（Firebase の代わり）
#  ・お店の方は「専用リンクの鍵」で、自分のお店の分だけ書ける。運営は合言葉（パスワード）でログインする
#  ・みんなが見る分（ひとこと・札・お知らせなど）は、1つのファイル site.json にまとめて出す
import os, re, ssl, sys, json, time, hmac, html, sqlite3, hashlib, secrets, smtplib, threading, unicodedata, urllib.request, urllib.parse, urllib.error
from email.message import EmailMessage
from datetime import datetime, timezone, timedelta
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
E = os.environ.get; JST = timezone(timedelta(hours=9))
HOME = E('MA_HOME', '/var/lib/mievegi-api'); PUB = E('MA_PUB', '/var/www/mievegi/cam/site'); BASE = E('MA_BASE', '/var/www/mievegi/cam/data'); OLDV = E('MA_OLDV', '/opt/mievegi-views')
PORT = int(E('MA_PORT', '8787')); DB = os.path.join(HOME, 'mievegi.db'); SMTPF = os.path.join(HOME, 'smtp.json'); LINEF = os.path.join(HOME, 'line.json'); LINE = E('MA_LINE', 'https://api.line.me/oauth2/v2.1/'); SSLC = lambda: ssl.create_default_context(cafile=E('MA_CA'))
DEMO = '2a9rnQ2yOG6uypxIOwax'; SAMPLE = '3go4jGCbB2bKiKDn62RB'
BACK = {'https://mievegi.com/owner.html', 'https://veggie-llc.github.io/mievegi-test/owner.html'}   # LINEから戻ってきてよいページ
ID = re.compile(r'[A-Za-z0-9_-]{1,64}'); SID = re.compile(r'[A-Za-z0-9]{15,40}')
SLOTS = {'p%d' % i for i in range(10)} | {'face'}
PUBLIC = {'mievegiProfile', 'mievegiTags', 'mievegiStatus', 'mievegiHidden', 'mievegiCams', 'directSales'}   # だれでも読める
ADMIN = PUBLIC | {'mievegiNotice', 'ownerLinks', 'cameraReports', 'cameraApplications', 'ownerMail'}   # ownerMail：カメラが止まったときの送り先（外には出さない）
MAILOK = re.compile(r'[A-Za-z0-9._%+\-]{1,64}@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)+')
L = threading.RLock()
class No(Exception):
    def __init__(s, code, why): s.code, s.why = code, why
def now(): return int(time.time() * 1000)
def today(n=0): return (datetime.now(JST) - timedelta(days=n)).strftime('%Y-%m-%d')
def opendb():
    c = sqlite3.connect(DB, check_same_thread=False, isolation_level=None); c.execute('pragma journal_mode=wal')
    c.executescript('''create table if not exists doc(coll text, id text, data text not null, at int, primary key(coll,id));
      create table if not exists views(day text, id text, n int, primary key(day,id));
      create table if not exists sess(h text primary key, exp int); create table if not exists conf(k text primary key, v text);'''); return c
C = None
def rd(coll, i):
    with L: r = C.execute('select data from doc where coll=? and id=?', (coll, i)).fetchone()
    return json.loads(r[0]) if r else None
def wr(coll, i, d):
    with L: C.execute('insert into doc values(?,?,?,?) on conflict(coll,id) do update set data=excluded.data, at=excluded.at', (coll, i, json.dumps(d, ensure_ascii=False), now()))
def rm(coll, i):
    with L: C.execute('delete from doc where coll=? and id=?', (coll, i))
def ls(coll):
    with L: return [(i, json.loads(d)) for i, d in C.execute('select id,data from doc where coll=? order by at desc', (coll,))]
def stamp(x, t):   # 「今の時刻」の印を、サーバーの時刻に置き換える
    if isinstance(x, dict): return {'$t': t} if x == {'$now': 1} else {str(k)[:60]: stamp(v, t) for k, v in list(x.items())[:200]}
    if isinstance(x, list): return [stamp(v, t) for v in x[:200]]
    if isinstance(x, float) and x != x: return None
    return x if isinstance(x, (str, int, float, bool)) or x is None else str(x)
# ---- 直売所の情報：写し（Firebase から写したもの）の上に、店主さん・運営が直した分を重ねる
def fval(x):
    if 'stringValue' in x: return x['stringValue']
    if 'booleanValue' in x: return x['booleanValue']
    if 'integerValue' in x: return int(x['integerValue'])
    if 'doubleValue' in x: return x['doubleValue']
    if 'geoPointValue' in x: return x['geoPointValue']
    if 'timestampValue' in x: return {'$t': int(datetime.fromisoformat(re.sub(r'\.(\d{1,6})\d*', lambda m: '.' + m[1].ljust(6, '0'), x['timestampValue']).replace('Z', '+00:00')).timestamp() * 1000)}
    if 'arrayValue' in x: return [v for v in (fval(y) for y in x['arrayValue'].get('values', [])) if v is not None]
    if 'mapValue' in x: return fdoc(x['mapValue'].get('fields', {}))
    return None   # 登録した人の番号などは持ってこない
def fdoc(f): return {k: v for k, v in ((k, fval(x)) for k, x in f.items()) if v is not None}
def base(i):
    try: return fdoc(json.load(open(os.path.join(BASE, 's', i + '.json')))['fields'])
    except (OSError, KeyError, ValueError): return None
def store(i):
    b, o = base(i), rd('directSales', i)
    return None if b is None and o is None else {**(b or {}), **(o or {})}
def camstores():
    try: return [(r['found']['name'].split('/')[-1], fdoc(r['found']['fields'])) for r in json.load(open(os.path.join(BASE, 'live.json')))['rows']]
    except (OSError, KeyError, ValueError): return []
# ---- みんなが見る分を1つのファイルに
def iso(x):
    if isinstance(x, dict): return datetime.fromtimestamp(x['$t'] / 1000, timezone.utc).isoformat().replace('+00:00', 'Z') if set(x) == {'$t'} else {k: iso(v) for k, v in x.items()}
    return [iso(v) for v in x] if isinstance(x, list) else x
def publish():
    with L:
        prof, tags = dict(ls('mievegiProfile')), dict(ls('mievegiTags')); ds = dict(ls('directSales')); out = {'updated': now()}
        out['says'] = {i: p['say'] for i, p in prof.items() if (p.get('say') or {}).get('text') and p['say'].get('date') == today()}
        out['stories'] = {i: {k: p.get(k, '') for k in ('story', 'title', 'storyAt')} for i, p in prof.items() if p.get('story')}
        out['tags'] = {i: {'date': t.get('date'), 'tags': t.get('tags', [])} for i, t in tags.items() if t.get('date') == today() and t.get('tags')}
        out['status'] = {i: {k: s.get(k) for k in ('maintenance', 'closedDate')} for i, s in ls('mievegiStatus') if s.get('maintenance') or s.get('closedDate') == today()}
        out['notice'] = {k: v for k, v in (rd('mievegiNotice', 'public') or {}).items() if k in ('text', 'link')}
        out['hidden'] = (rd('mievegiHidden', 'map') or {}).get('ids', []); out['cams'] = (rd('mievegiCams', 'map') or {}).get('cams', {})
        out['hours'] = {i: d['businessHours'] for i, d in ds.items() if d.get('businessHours') and i != DEMO and not d.get('mievegiCreated')}
        out['added'] = [{'id': i, **{k: v for k, v in d.items() if k in ('name', 'prefecture', 'city', 'otherCityAddress', 'category', 'description', 'url', 'location', 'businessHours', 'realtimeview')}}
                        for i, d in ds.items() if d.get('mievegiPublished') is True or i == DEMO]
        b = json.dumps(iso(out), ensure_ascii=False, separators=(',', ':')).encode(); p = os.path.join(PUB, 'site.json')
        open(p + '.t', 'wb').write(b); os.chmod(p + '.t', 0o644); os.replace(p + '.t', p)
# ---- 書いてよい内容かを確かめる（お店の方の分）
def txt(v, n): return str(v if v is not None else '')[:n]
def link(v): v = txt(v, 300).strip(); return v if re.match(r'https?://[^\s"\'<>]+$', v) else ''
def when(d, k): return d[k] if isinstance(d.get(k), dict) and set(d[k]) == {'$t'} else None
def day(v): return v if isinstance(v, str) and re.fullmatch(r'\d{4}-\d\d-\d\d', v) else ''
def pct(v): return round(max(0, min(100, float(v or 0))), 2)
def hm(v): return v if isinstance(v, str) and re.fullmatch(r'\d{1,2}:\d\d', v) else ''
def owner_clean(coll, d):
    o = {}
    if coll == 'mievegiProfile':
        for k, n in (('title', 30), ('story', 400), ('intro', 600), ('maker', 20)):
            if k in d: o[k] = txt(d[k], n)
        if isinstance(d.get('links'), dict): o['links'] = {k: link(d['links'].get(k)) for k in ('instagram', 'line', 'web')}
        if isinstance(d.get('say'), dict):
            s = d['say']; o['say'] = {'text': txt(s.get('text'), 60), 'kind': s.get('kind') if s.get('kind') in ('new', 'few', 'sold', 'msg') else 'msg', 'date': day(s.get('date')), 'at': txt(s.get('at'), 8)}
        for k in ('storyAt', 'updatedAt'):
            if when(d, k): o[k] = d[k]
    elif coll == 'mievegiTags':
        o = {'date': day(d.get('date')), 'updatedAt': {'$t': now()}, 'tags': [{**{'x': pct(t.get('x')), 'y': pct(t.get('y')), 'kind': t.get('kind') if t.get('kind') in ('new', 'pick', 'few', 'sold') else 'new', 'name': txt(t.get('name'), 20), 'price': txt(t.get('price'), 12)},
             **({'cam': max(0, min(9, int(t['cam'])))} if isinstance(t.get('cam'), int) else {})} for t in (d.get('tags') or [])[:12] if isinstance(t, dict)]}
    elif coll == 'mievegiStatus': o = {'maintenance': d.get('maintenance') is True, 'note': txt(d.get('note'), 500), 'closedDate': day(d.get('closedDate')), 'since': {'$t': now()}}
    elif coll == 'directSales':
        bh = d.get('businessHours')
        if set(d) != {'businessHours'} or not isinstance(bh, dict): raise No(403, 'only-hours')
        for k in ('sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'publicHoliday'):
            b = bh.get(k) or {}; r = lambda x: {'start': hm((x or {}).get('start')), 'end': hm((x or {}).get('end'))}
            o[k] = {'inputType': b.get('inputType') if b.get('inputType') in ('0', '1', '3', '4') else '4', 'dayHour': r(b.get('dayHour')), 'showCamera': r(b.get('showCamera'))}
        o = {'businessHours': o}
    elif coll == 'photo':
        s = d.get('data')
        if not isinstance(s, str) or len(s) > 1_000_000 or not re.fullmatch(r'data:image/jpeg;base64,[A-Za-z0-9+/=]+', s): raise No(400, 'bad-photo')
        o = {'data': s, 'createdAt': {'$t': now()}}
    return o
# ---- 使いすぎ・あてずっぽうを止める
hits = {}
def limit(name, who, n, sec):
    with L:
        t = time.time(); k = (name, who); q = [x for x in hits.get(k, []) if x > t - sec]
        if len(q) >= n: raise No(429, 'too-many')
        q.append(t); hits[k] = q
        if len(hits) > 20000: hits.clear()
def pwhash(p, salt): return hashlib.scrypt(p.encode(), salt=salt, n=2 ** 14, r=8, p=1).hex()
def conf(k, v=None):
    with L:
        if v is not None: C.execute('insert or replace into conf values(?,?)', (k, v)); return v
        r = C.execute('select v from conf where k=?', (k,)).fetchone(); return r[0] if r else None
def split(p):
    x = str(p or '').split('/')
    if len(x) == 2 and x[0] in ADMIN and ID.fullmatch(x[1]): return x[0], x[1], None
    if len(x) == 4 and x[0] == 'mievegiProfile' and SID.fullmatch(x[1]) and x[2] == 'photos' and x[3] in SLOTS: return '/'.join(x[:3]), x[3], x[1]
    raise No(400, 'bad-path')
class H(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'; server_version = 'mievegi'; sys_version = ''; timeout = 30
    def log_message(s, *a): pass
    def out(s, code, obj=None):
        b = json.dumps(obj if obj is not None else {}, ensure_ascii=False).encode(); s.send_response(code)
        for k, v in (('Content-Type', 'application/json; charset=utf-8'), ('Content-Length', str(len(b))), ('Cache-Control', 'no-store'), ('Access-Control-Allow-Origin', '*'), ('Access-Control-Allow-Headers', 'content-type, x-key, authorization'),
                     ('Access-Control-Allow-Methods', 'GET, POST'), ('Access-Control-Max-Age', '86400'), ('X-Content-Type-Options', 'nosniff')): s.send_header(k, v)
        s.end_headers(); s.wfile.write(b)
    def ip(s): return s.headers.get('X-Real-IP') or s.client_address[0]
    def admin(s):
        a = s.headers.get('Authorization') or ''
        if not a.startswith('Bearer '): return False
        with L: return C.execute('select 1 from sess where h=? and exp>?', (hashlib.sha256(a[7:].encode()).hexdigest(), now())).fetchone() is not None
    def link(s):   # 専用リンクの鍵 → お店
        k = s.headers.get('X-Key') or ''
        if not re.fullmatch(r'[A-Za-z0-9_-]{20,64}', k): return None
        l = rd('ownerLinks', k)
        if not l or l.get('active') is not True: limit('badkey', s.ip(), 60, 600); return None
        return l
    def do_OPTIONS(s): s.out(200)
    def do_GET(s): s.go('GET')
    def do_POST(s): s.go('POST')
    def go(s, m):
        try:
            n = int(s.headers.get('Content-Length') or 0)
            if n > 1_200_000: s.close_connection = True; raise No(413, 'too-big')
            body = s.rfile.read(n) if n else b''; u = urllib.parse.urlparse(s.path); q = {k: v[0] for k, v in urllib.parse.parse_qs(u.query).items()}
            try: d = json.loads(body) if body else {}
            except ValueError: raise No(400, 'bad-json')
            if not isinstance(d, dict): raise No(400, 'bad-json')
            f = getattr(s, m + '_' + u.path.replace('/api/', '', 1), None)
            if not u.path.startswith('/api/') or not f: raise No(404, 'not-found')
            s.out(200, f(q, d))
        except No as e: s.out(e.code, {'error': e.why})
        except (BrokenPipeError, ConnectionResetError, TimeoutError): pass
        except (ValueError, TypeError, AttributeError, KeyError) as e: print('bad', type(e).__name__, flush=True); s.out(400, {'error': 'bad-request'})
        except Exception as e: print('err', type(e).__name__, e, flush=True); s.out(500, {'error': 'server'})
    def GET_health(s, q, d): return {'ok': 1}
    def GET_link(s, q, d):
        l = s.link(); return {'data': {k: l[k] for k in ('directSaleId', 'storeName', 'active') if k in l} if l else None}
    def shop(s):
        l = s.link()
        if not l or l['directSaleId'] == DEMO: raise No(403, 'permission-denied')
        return l['directSaleId']
    def GET_mail(s, q, d): return {'mail': (rd('ownerMail', s.shop()) or {}).get('mail', '')}
    def POST_mail(s, q, d):   # お店の方が、自分のお店のお知らせ先を直す
        i = s.shop(); m = str(d.get('mail') or '').strip(); limit('mail', i, 20, 3600)
        if m and (len(m) > 160 or not MAILOK.fullmatch(m)): raise No(400, 'bad-mail')
        if m: wr('ownerMail', i, {'mail': m, 'by': 'owner', 'updatedAt': {'$t': now()}})
        else: rm('ownerMail', i)
        return {}
    def GET_smtp(s, q, d):   # 自動メールの送信用パスワードが入っているか（中身は返さない）
        if not s.admin(): raise No(403, 'permission-denied')
        return {'on': os.path.exists(SMTPF)}
    def POST_smtp(s, q, d):   # 運営が送信用パスワード（Gmailのアプリ パスワード）を入れる。送れるか確かめてから、この中だけに保存する
        if not s.admin(): raise No(403, 'permission-denied')
        limit('smtp', '', 10, 3600); p = re.sub(r'\s', '', unicodedata.normalize('NFKC', str(d.get('pass') or ''))).lower()
        if not re.fullmatch(r'[a-z]{16}', p): raise No(400, 'bad-pass')
        u = 'info@veggiejapan.com'; m = EmailMessage(); m['From'] = m['To'] = u; m['Subject'] = '【見えベジ】自動メールの準備ができました'
        m.set_content('見えベジです。\nカメラが止まったお店に、このアドレスから自動でメールを送ります。\n\n※このメールは自動で送っています。')
        try:
            with smtplib.SMTP_SSL(E('MA_SMTPHOST', 'smtp.gmail.com'), int(E('MA_SMTPPORT', '465')), timeout=20, context=SSLC()) as x: x.login(u, p); x.send_message(m)
        except smtplib.SMTPAuthenticationError: raise No(401, 'wrong')
        except (OSError, smtplib.SMTPException) as e: print('smtp', type(e).__name__, flush=True); raise No(502, 'no-send')
        o = os.umask(0o077)
        try: open(SMTPF + '.t', 'w').write(json.dumps({'user': u, 'pass': p})); os.replace(SMTPF + '.t', SMTPF)
        finally: os.umask(o)
        return {'on': True}
    # ---- お店の方のLINEログイン
    #  ・最初の1回だけ専用リンクから「LINEでつなぐ」を押すと、そのLINEとお店が結びつく。次からはLINEだけで入れる
    #  ・結びつきは「どの専用リンクから来たか」で覚える。そのリンクを無効にすると、LINEからも入れなくなる
    #  ・LINEの名前・写真・メールは受け取らない（番号だけ）
    def GET_line(s, q, d):
        try: return {'id': json.load(open(LINEF))['id']}
        except (OSError, ValueError, KeyError): return {'id': ''}
    def POST_linecfg(s, q, d):   # 運営が、LINEログインのチャネルIDと秘密の鍵を入れる
        if not s.admin(): raise No(403, 'permission-denied')
        i, k = (re.sub(r'\s', '', unicodedata.normalize('NFKC', str(d.get(x) or ''))) for x in ('id', 'secret'))
        if d.get('off') is True:
            if os.path.exists(LINEF): os.remove(LINEF)
            return {'id': ''}
        if not re.fullmatch(r'\d{8,12}', i) or not re.fullmatch(r'[0-9a-f]{32}', k): raise No(400, 'bad-line')
        o = os.umask(0o077)
        try: open(LINEF + '.t', 'w').write(json.dumps({'id': i, 'secret': k})); os.replace(LINEF + '.t', LINEF)
        finally: os.umask(o)
        return {'id': i}
    def POST_line(s, q, d):
        limit('line', s.ip(), 30, 600)
        try: cf = json.load(open(LINEF))
        except (OSError, ValueError): raise No(409, 'no-line')
        code, ver, nonce, back = (str(d.get(x) or '')[:600] for x in ('code', 'verifier', 'nonce', 'back'))
        if back not in BACK or not code or not re.fullmatch(r'[A-Za-z0-9_-]{43,128}', ver) or not re.fullmatch(r'[A-Za-z0-9_-]{20,64}', nonce): raise No(400, 'bad-request')
        def ask(p, o):
            try: return json.loads(urllib.request.urlopen(urllib.request.Request(LINE + p, urllib.parse.urlencode(o).encode()), timeout=15, context=SSLC() if LINE.startswith('https') else None).read(200000))
            except urllib.error.HTTPError as e: print('line', p, e.code, flush=True); raise No(401, 'line-ng')
            except OSError as e: print('line', p, type(e).__name__, flush=True); raise No(502, 'line-off')
        tk = ask('token', {'grant_type': 'authorization_code', 'code': code, 'redirect_uri': back, 'client_id': cf['id'], 'client_secret': cf['secret'], 'code_verifier': ver})
        v = ask('verify', {'id_token': tk.get('id_token') or '', 'client_id': cf['id'], 'nonce': nonce})
        if v.get('aud') != cf['id'] or v.get('nonce') != nonce or not re.fullmatch(r'U[0-9a-f]{32}', str(v.get('sub'))): raise No(401, 'line-ng')
        i = hashlib.sha256(('line:' + v['sub']).encode()).hexdigest(); key = str(d.get('key') or '')
        with L:
            u = rd('ownerLine', i) or {'keys': []}
            if key:
                l = rd('ownerLinks', key) if re.fullmatch(r'[A-Za-z0-9_-]{20,64}', key) else None
                if not l or l.get('active') is not True: limit('badkey', s.ip(), 60, 600); raise No(403, 'permission-denied')
                if l['directSaleId'] == DEMO: raise No(403, 'permission-denied')
                if key not in u['keys']: u['keys'] = (u['keys'] + [key])[-30:]
            got = [(k, rd('ownerLinks', k)) for k in u['keys']]; got = [(k, l) for k, l in got if l and l.get('active') is True]
            if u['keys']: wr('ownerLine', i, {'keys': [k for k, _ in got], 'at': {'$t': now()}})
        return {'shops': [{'id': l['directSaleId'], 'name': l.get('storeName', ''), 'key': k} for k, l in got]}
    def GET_doc(s, q, d):
        c, i, sub = split(q.get('p'))
        if not (c in PUBLIC or sub or (c == 'mievegiNotice' and (i == 'public' or s.link())) or s.admin()): raise No(403, 'permission-denied')
        r = store(i) if c == 'directSales' else rd(c, i)
        if c == 'mievegiStatus' and r and not s.admin() and (s.link() or {}).get('directSaleId') != i: r = {k: v for k, v in r.items() if k != 'note'}
        return {'data': r}
    def GET_col(s, q, d):
        p = q.get('p') or ''; m = re.fullmatch(r'mievegiProfile/([A-Za-z0-9]{15,40})/photos', p)
        if not m and (p not in ADMIN or not s.admin()): raise No(403, 'permission-denied')
        r = ls(p)
        if p == 'directSales': have = {i for i, _ in r}; r = [(i, store(i)) for i, _ in r] + [(i, x) for i, x in camstores() if i not in have]
        return {'docs': [{'id': i, 'data': x} for i, x in r[:1000]]}
    def POST_op(s, q, d):
        op, p, data = d.get('op'), str(d.get('p') or ''), d.get('data')
        if op not in ('set', 'merge', 'update', 'delete', 'add'): raise No(400, 'bad-op')
        if op != 'delete' and not isinstance(data, dict): raise No(400, 'bad-data')
        data = stamp(data, now()) if data else {}; adm = s.admin(); lk = None if adm else s.link()
        if not adm and not lk: raise No(403, 'permission-denied')
        if lk: limit('write', lk['directSaleId'], 150, 600)
        if op == 'add':
            if p == 'cameraReports' and lk: data = {'directSaleId': lk['directSaleId'], 'storeName': txt(data.get('storeName'), 80), 'note': txt(data.get('note'), 500), 'showMaintenance': data.get('showMaintenance') is True, 'status': 'new', 'createdAt': {'$t': now()}}
            elif not adm or p not in ('directSales', 'cameraReports'): raise No(403, 'permission-denied')
            i = ''.join(secrets.choice('ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789') for _ in range(20)); wr(p, i, data)
            if p == 'cameraReports': mail('カメラの報告：' + data.get('storeName', ''), {'直売所': data.get('storeName'), '内容': data.get('note') or '（メモなし）'})
            if p == 'directSales': publish()
            return {'id': i}
        c, i, sub = split(p)
        with L:
            if lk:
                if (sub or i) != lk['directSaleId'] or not (sub or c in ('mievegiProfile', 'mievegiTags', 'mievegiStatus', 'directSales')): raise No(403, 'permission-denied')
                if op == 'delete':
                    if not sub and c != 'mievegiTags': raise No(403, 'permission-denied')
                else:
                    if c == 'directSales' and op != 'update': raise No(403, 'permission-denied')
                    data = owner_clean('photo' if sub else c, data)
            if c == 'ownerMail' and op != 'delete' and not (len(str(data.get('mail'))) <= 160 and MAILOK.fullmatch(str(data.get('mail')))): raise No(400, 'bad-mail')
            old = rd(c, i)
            if op == 'delete':
                rm(c, i)
                if c == 'directSales' and not base(i): rm('ownerMail', i)
            elif op == 'set': wr(c, i, data)
            else:
                if op == 'update' and old is None and not (c == 'directSales' and base(i)): raise No(404, 'not-found')
                wr(c, i, {**(old or {}), **data})
            publish()
        return {}
    def POST_apply(s, q, d):   # カメラの申し込み（だれでも送れる）
        limit('apply', s.ip(), 8, 3600); limit('applyall', '', 200, 86400)
        o = {k: txt(d.get(k), n).strip() for k, n in (('name', 80), ('shop', 80), ('area', 120), ('qty', 30), ('model', 80), ('tel', 40), ('mail', 160), ('message', 2000))}
        if not o['name'] or not o['shop'] or not re.fullmatch(r'[^@\s]+@[^@\s]+\.[^@\s]+', o['mail']): raise No(400, 'need-fields')
        if not re.search(r'[ぁ-んァ-ヶ一-龠々]', o['name'] + o['shop'] + o['area'] + re.sub(r'【[^】]*】', '', o['message'])): raise No(400, 'spam')   # 意味のない英字だけの迷惑送信
        wr('cameraApplications', secrets.token_hex(10), {**o, 'status': 'new', 'createdAt': {'$t': now()}}); return {}
    def POST_hit(s, q, d):   # 売場が見られた回数（だれが見たかは残さない）
        i = str(d.get('id') or '')
        if not SID.fullmatch(i): raise No(400, 'bad-id')
        limit('hit', s.ip(), 120, 3600)
        if not os.path.exists(os.path.join(BASE, 's', i + '.json')) and rd('directSales', i) is None: raise No(404, 'not-found')
        with L: C.execute('insert into views values(?,?,1) on conflict(day,id) do update set n=n+1', (today(), i))
        return {}
    def GET_views(s, q, d):
        i = q.get('id') or ''; l = s.link(); own = s.admin() or (l and l['directSaleId'] == i)
        if not SID.fullmatch(i) or not own: raise No(403, 'permission-denied')
        def got(x):
            try: r = json.load(open(os.path.join(OLDV, x + '.json')))
            except (OSError, ValueError): r = {}
            with L:
                for dd, n in C.execute('select day,n from views where id=?', (x,)): r[dd] = r.get(dd, 0) + n
            return sorted(r.items())
        r = got(i); return {'days': r, 'sample': False} if r and i != DEMO else {'days': got(SAMPLE), 'sample': True}
    def POST_login(s, q, d):
        limit('login', s.ip(), 8, 900); limit('loginall', '', 40, 900); h = conf('pw')
        if not h: raise No(409, 'no-password')
        salt, want = h.split(':')
        if not hmac.compare_digest(pwhash(str(d.get('pw') or '')[:200], bytes.fromhex(salt)), want): raise No(401, 'wrong')
        t = secrets.token_urlsafe(32)
        with L: C.execute('delete from sess where exp<?', (now(),)); C.execute('insert into sess values(?,?)', (hashlib.sha256(t.encode()).hexdigest(), now() + 30 * 864 * 10 ** 5))
        return {'token': t}
    def GET_me(s, q, d): return {'admin': s.admin()}
    def POST_logout(s, q, d):
        a = s.headers.get('Authorization') or ''
        with L: C.execute('delete from sess where h=?', (hashlib.sha256(a[7:].encode()).hexdigest(),))
        return {}
    def POST_import(s, q, d):   # Firebase からの引っ越し（運営だけ）。もうある分は上書きしない
        if not s.admin(): raise No(403, 'permission-denied')
        n = 0
        for c in ('ownerLinks', 'cameraReports', 'cameraApplications', 'directSales'):
            for x in (d.get(c) or [])[:2000]:
                i, v = x.get('id'), fdoc(x.get('fields') or {})
                if isinstance(i, str) and ID.fullmatch(i) and rd(c, i) is None and not (c == 'directSales' and base(i)): wr(c, i, v); n += 1
        publish(); return {'added': n}
def mail(sub, o):   # 運営へのお知らせ（申し込みと同じ FormSubmit）。届かなくても保存はできている
    if E('MA_NOMAIL'): return
    def go():
        try:
            r = urllib.request.Request('https://formsubmit.co/ajax/info@veggiejapan.com', json.dumps({'_subject': '【見えベジ】' + sub, '_template': 'table', '_captcha': 'false', **o}, ensure_ascii=False).encode(),
                {'Content-Type': 'application/json', 'Accept': 'application/json', 'Origin': 'https://mievegi.com', 'Referer': 'https://mievegi.com/', 'User-Agent': 'Mozilla/5.0'}); urllib.request.urlopen(r, timeout=20).read()
        except Exception as e: print('mail', type(e).__name__, flush=True)
    threading.Thread(target=go, daemon=True).start()
def reset_demo():   # テスト店は毎晩、決めておいた状態に戻す
    b = rd('_demo', 'base')
    if not b: return
    with L:
        rm('mievegiTags', DEMO); wr('mievegiStatus', DEMO, {'maintenance': False, 'note': '', 'since': {'$t': now()}})
        wr('mievegiProfile', DEMO, {**b['profile'], 'storyAt': {'$t': now()}, 'updatedAt': {'$t': now()}})
        for i, _ in ls('mievegiProfile/' + DEMO + '/photos'):
            if i not in b['photos']: rm('mievegiProfile/' + DEMO + '/photos', i)
        for i, p in b['photos'].items(): wr('mievegiProfile/' + DEMO + '/photos', i, {'data': p, 'createdAt': {'$t': now()}})
        if b.get('businessHours'): wr('directSales', DEMO, {**(rd('directSales', DEMO) or {}), 'businessHours': b['businessHours']})
def nightly():
    last = today() if datetime.now(JST).hour >= 4 else ''; d0 = today()
    while True:
        try:
            if today() != d0: d0 = today(); publish()      # 日付が変わったら、昨日のひとこと・札を下げる
            if today() != last and datetime.now(JST).hour >= 4:
                last = today(); os.makedirs(HOME + '/backup', exist_ok=True); x = sqlite3.connect(os.path.join(HOME, 'backup', today() + '.db'))
                with L: C.backup(x)
                x.close()
                for f in sorted(os.listdir(HOME + '/backup'))[:-14]: os.remove(os.path.join(HOME, 'backup', f))
                reset_demo(); publish()
        except Exception as e: print('night', e, flush=True)
        time.sleep(30)
def migrate():   # 公開されている分を、テスト用データベースから持ってくる（読むだけ）
    F = E('MA_FIRE', 'https://firestore.googleapis.com/v1/projects/veggielcc-development/databases/(default)/documents/')
    def g(p, miss=None):
        try: return json.loads(urllib.request.urlopen(F + p, timeout=60).read())
        except urllib.error.HTTPError as e:
            if e.code == 404: return miss
            raise
    nid = lambda d: d['name'].split('/')[-1]; n = {}
    def put(c, i, v):
        if rd(c, i) is None: wr(c, i, v); n[c] = n.get(c, 0) + 1
    for c in ('mievegiProfile', 'mievegiTags', 'mievegiStatus', 'mievegiNotice', 'mievegiHidden', 'mievegiCams'):
        for d in g(c + '?pageSize=300', {}).get('documents', []): put(c, nid(d), fdoc(d.get('fields', {})))
    for i, _ in ls('mievegiProfile'):
        for d in g('mievegiProfile/' + i + '/photos?pageSize=20', {}).get('documents', []): put('mievegiProfile/' + i + '/photos', nid(d), fdoc(d['fields']))
    for d in g('directSales?pageSize=300', {}).get('documents', []):
        v = fdoc(d.get('fields', {}))
        if nid(d) == DEMO or v.get('mievegiPublished') is True or v.get('mievegiCreated'): put('directSales', nid(d), v)
    k = 'aBm7wTxDcNj2ui6I4x-p4aV0KfZqeaFz'; l = g('ownerLinks/' + k)
    if l: put('ownerLinks', k, fdoc(l['fields']))
    b = json.loads(urllib.request.urlopen(E('MA_DEMO', 'https://raw.githubusercontent.com/veggie-llc/mievegi-test/demo-base/demo-base.json'), timeout=60).read())
    pr = fdoc(b['profile']); pr.pop('storyAt', 0); pr.pop('updatedAt', 0)
    put('_demo', 'base', {'profile': pr, 'photos': {i: fval(p) for i, p in b['photos'].items()}, 'businessHours': fval(b['businessHours'])}); print('引き継ぎ', n)
if __name__ == '__main__':
    import urllib.error
    os.umask(0o077); os.makedirs(HOME, exist_ok=True); C = opendb()
    if 'migrate' in sys.argv: migrate(); publish(); sys.exit()
    if 'passwd' in sys.argv:
        import getpass
        a = getpass.getpass('new password (10+): ')
        if len(a) < 10: print('NG: too short'); sys.exit(1)
        if a != getpass.getpass('again: '): print('NG: not same'); sys.exit(1)
        x = secrets.token_bytes(16); conf('pw', x.hex() + ':' + pwhash(a, x)); C.execute('delete from sess'); print('OK-PASSWORD'); sys.exit()
    publish(); threading.Thread(target=nightly, daemon=True).start()
    ThreadingHTTPServer.daemon_threads = True; ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()
PY
chmod 755 /opt/mievegi-api; chmod 644 /opt/mievegi-api/api.py
cat > /opt/mievegi-api/views.py <<'PY'
# 旧サイトで見られた回数を、1日1回写す（旧サイトを止めるまで）
import json, os, urllib.request, urllib.parse
O = '/opt/mievegi-views'; B = 'https://firestore.googleapis.com/v1/projects/veggielcc-production/databases/(default)/documents/directSales/'
n = 0
for r in json.load(open('/var/www/mievegi/cam/data/live.json'))['rows']:
    i = r['found']['name'].split('/')[-1]; out, tok = {}, ''
    try:
        while True:
            j = json.loads(urllib.request.urlopen(B + i + '/count/camera_watch_count/counts?pageSize=300' + ('&pageToken=' + urllib.parse.quote(tok, safe='') if tok else ''), timeout=60).read())
            for d in j.get('documents', []): out[d['name'].split('/')[-1]] = int(d.get('fields', {}).get('total', {}).get('integerValue', 0))
            tok = j.get('nextPageToken')
            if not tok: break
    except Exception as e: print(i, e); continue
    p = os.path.join(O, i + '.json'); old = json.load(open(p)) if os.path.exists(p) else {}
    if len(out) < len(old): continue
    json.dump(out, open(p + '.t', 'w')); os.chmod(p + '.t', 0o644); os.replace(p + '.t', p); n += 1
print('views', n)
PY
cat > /etc/systemd/system/mievegi-api.service <<'EOF'
[Unit]
Description=mievegi saving service
After=network-online.target
[Service]
User=mvapi
Environment=PYTHONUNBUFFERED=1
ExecStart=/usr/bin/python3 /opt/mievegi-api/api.py
Restart=always
RestartSec=5
MemoryMax=300M
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ReadWritePaths=/var/lib/mievegi-api /var/www/mievegi/cam/site
[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/mievegi-views.service <<'EOF'
[Unit]
Description=mievegi old view counts
[Service]
Type=oneshot
ExecStart=/usr/bin/python3 /opt/mievegi-api/views.py
EOF
cat > /etc/systemd/system/mievegi-views.timer <<'EOF'
[Unit]
Description=daily old view counts
[Timer]
OnCalendar=*-*-* 03:40:00
Persistent=true
[Install]
WantedBy=timers.target
EOF
cat > /etc/nginx/snippets/mievegi-api.conf <<'EOF'
location /api/ {
  proxy_pass http://127.0.0.1:8787;
  proxy_set_header X-Real-IP $remote_addr;
  client_max_body_size 1200k;
  proxy_read_timeout 30s;
}
EOF
F=/etc/nginx/sites-available/mievegi
if ! grep -q mievegi-api $F; then
  cp $F /root/nginx-mievegi.bak
  sed -i 's#^\( *\)location /cam/ {#\1include snippets/mievegi-api.conf;\n&#' $F
fi
nginx -t || { cp /root/nginx-mievegi.bak $F; echo NG-NGINX; exit 1; }
[ -f /var/lib/mievegi-api/mievegi.db ] || runuser -u mvapi -- python3 /opt/mievegi-api/api.py migrate
systemctl daemon-reload && systemctl enable --now mievegi-api.service mievegi-views.timer && systemctl restart mievegi-api.service
systemctl start mievegi-views.service || true
systemctl reload nginx; sleep 2
systemctl is-active mievegi-api.service mievegi-data.service mievegi-day.service mievegi-thumbs.service
curl -s https://cam.mievegi.com/api/health; echo; du -sh /opt/mievegi-views /var/lib/mievegi-api
echo OK-API
