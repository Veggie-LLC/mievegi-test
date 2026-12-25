# mievegi.com の本公開用のサイト一式を、テスト版から作る。
#   python3 tools/build-site.py ../mievegi-pub/<公開前の置き場所> --pre   … 公開前の確認用（検索に出ない）
#   python3 tools/build-site.py ../mievegi-pub                          … 本公開（1/5）
import re, sys, shutil, pathlib, subprocess, tempfile
root = pathlib.Path(__file__).resolve().parent.parent
out = pathlib.Path(sys.argv[1]).resolve(); PRE = '--pre' in sys.argv; OWNER = '--owner' in sys.argv   # --owner … 店主さんのページだけを先に置く
out.mkdir(parents=True, exist_ok=True)
TEST = 'https://veggie-llc.github.io/mievegi-test/'; SITE = 'https://mievegi.com/'
HIDE = ['山田農園']   # 確認用に作ったお店。本公開では出さない
GA = '''<script async src="https://www.googletagmanager.com/gtag/js?id=G-Q77NX7ZXLL"></script>
<script>window.dataLayer=window.dataLayer||[];function gtag(){dataLayer.push(arguments)}gtag('js',new Date());gtag('config','G-Q77NX7ZXLL');</script>
'''
NOIDX = '<meta name="robots" content="noindex,nofollow">\n'
def rep(s, a, b, n=1):
    if s.count(a) < 1: sys.exit('見つかりません: ' + a[:70])
    return s.replace(a, b) if n == 0 else s.replace(a, b, n)
def strip(s): return re.sub(r'<p class="test"[^>]*>[^<]*</p>\n?', '', s)
FILTER = "  state.stores = state.stores.filter(st => !st.test && !%s.includes(st.name));\n  for (const k of ['says', 'stories', 'tags']) if (state[k]) delete state[k][DEV_STORE];\n" % repr(HIDE)
MARK = '  // 運営が管理画面で結びつけた自社カメラの画像を出す\n'
# --- トップ
s = (root / 'index.html').read_text()
s = strip(re.sub(r'<meta name="robots"[^>]*>\n', '', s))
s = rep(s, '<title>見えベジ（テスト版）</title>', '<title>見えベジ｜直売所の今が、スマホで見える</title>')
D = '近くの直売所の売場を、カメラの写真でそのまま見られます。行く前に、今日の野菜をスマホで確認。地図では全国の直売所も探せます。'
s = re.sub(r'<meta name="description" content="[^"]*">', f'''<meta name="description" content="{D}">
<link rel="canonical" href="{SITE}">
<meta property="og:title" content="見えベジ｜直売所の今が、スマホで見える">
<meta property="og:description" content="行く前に、今日の野菜をスマホで確認。">
<meta property="og:url" content="{SITE}">
<meta property="og:type" content="website">
<meta property="og:image" content="{SITE}ogp.png">
<meta name="twitter:card" content="summary_large_image">''', s, count=1)
s = rep(s, "const PAGE = /chokubai\\.html$/.test(location.pathname) ? 'chokubai' : 'top';", "const PAGE = 'top';")
s = s.replace('href="chokubai.html"', 'href="camera.html"')
s = rep(s, MARK, FILTER + MARK)
s = rep(s, '</head>', GA + '</head>')
s = rep(s, '  <div style="margin-top:6px">お問い合わせ：info@veggiejapan.com</div>', '  <div style="margin-top:6px">お問い合わせ：info@veggiejapan.com</div>\n  <div style="margin-top:8px;font-size:12px"><a href="https://www.veggiejapan.com/">運営会社</a>　<a href="https://docs.google.com/document/d/1-iEbkh0vGpKU9Lza1iSMR4xVcvpbLMOvKLxCqj1vnbk/edit?usp=sharing">プライバシーポリシー</a><br>利用状況を知るために、Googleアナリティクスを使っています。</div>')
pages = {'index.html': s}
# --- カメラのページ（今 mievegi.com で公開しているものと同じ作り方）
with tempfile.TemporaryDirectory() as t:
    subprocess.run([sys.executable, str(root / 'tools/build-public.py'), t], check=True, stdout=subprocess.DEVNULL)
    c = (pathlib.Path(t) / 'camera.html').read_text()
c = c.replace(TEST, '').replace('href="chokubai.html"', 'href="camera.html"'); c = rep(c, '<a href="./">見えベジ（近日公開）</a>', '<a href="./">売場をみる</a>')
c = rep(c, "  state.stores = state.stores.filter(st => !st.test);\n", ''); c = rep(c, MARK, FILTER + MARK)
pages['camera.html'] = c
# --- お店のページ・店主さん・運営・札
for f, title in (('hp.html', '直売所のページ｜見えベジ'), ('owner.html', '見えベジ 直売所の方専用ページ'), ('reports.html', '見えベジ 運営の管理画面 報告'), ('admin.html', '見えベジ 運営の管理画面'), ('sign.html', None)):
    x = strip((root / f).read_text()).replace('href="chokubai.html"', 'href="camera.html"')
    if title: x = re.sub(r'<title>[^<]*</title>', f'<title>{title}</title>', x, count=1)
    if f == 'hp.html':
        x = re.sub(r"document\.getElementById\('testNote'\)\.textContent = PROD\n[^;]*;\n", '', x); x = re.sub(r"if \(q\.get\('sample'\) === '1'\) document\.getElementById\('testNote'\)\.remove\(\);[^\n]*\n", '', x)
        x = rep(x, '</head>', GA + '</head>')
    pages[f] = x.replace(TEST, SITE)
if OWNER: pages = {k: pages[k] for k in ('owner.html', 'hp.html')}
for f, x in pages.items():
    if PRE: x = re.sub(r'<meta name="robots"[^>]*>\n', '', x); x = rep(x, '<meta charset="utf-8">\n' if '<meta charset="utf-8">\n' in x else '<meta charset="utf-8">', '<meta charset="utf-8">\n' + NOIDX)
    head = re.sub(r'<script.*', '', x, flags=re.S)
    if 'テスト版' in re.sub(r'<script\b.*?</script>', '', x, flags=re.S): sys.exit(f + ' にテスト版の表示が残っています')
    if TEST in x: sys.exit(f + ' にテスト版へのリンクが残っています')
    (out / f).write_text(x)
for f in ('japanese-holidays.min.js', 'stores.js', 'tags.js', 'cams.js', 'mv-db.js', 'geo.json'): shutil.copy(root / f, out / f)
for d in ('ph', 'img', 'brand'):
    if (root / d).is_dir(): shutil.copytree(root / d, out / d, dirs_exist_ok=True)
if not PRE and not OWNER:
    (out / 'robots.txt').write_text('User-agent: *\nDisallow: /owner.html\nDisallow: /reports.html\nDisallow: /admin.html\nSitemap: https://mievegi.com/sitemap.xml\n')
    (out / 'sitemap.xml').write_text('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://mievegi.com/</loc></url><url><loc>https://mievegi.com/camera.html</loc></url></urlset>\n')
print('できました:', out, '（公開前）' if PRE else '（本公開）', ', '.join(pages))
