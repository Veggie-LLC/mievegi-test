# mievegi.com（公開用）のカメラ販売ページ camera.html を index.html から作る。
# 見えベジ本体の公開までは、mievegi.com にはカミングスーンとこのページだけを出す。
#   python3 tools/build-public.py ../mievegi-site
# 作ったあと、出力先のフォルダで保存（コミット）して公開する。
import re, shutil, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
out = pathlib.Path(sys.argv[1]).resolve()
TEST = 'https://veggie-llc.github.io/mievegi-test/'
PRIVACY = 'https://docs.google.com/document/d/1-iEbkh0vGpKU9Lza1iSMR4xVcvpbLMOvKLxCqj1vnbk/edit?usp=sharing'
s = (root / 'index.html').read_text()


def rep(a, b, count=1):
    global s
    if a not in s:
        sys.exit('見つかりません: ' + a[:60])
    s = s.replace(a, b, count)


s = re.sub(r'<meta name="robots" content="[^"]*">\n', '', s, count=1)
rep('<title>見えベジ（テスト版）</title>', '<title>見えベジカム｜置くだけで、売場がスマホに</title>')
s = re.sub(r'<meta name="description" content="[^"]*">',
           '<meta name="description" content="直売所・道の駅の直売コーナーへ。工事なし・Wi-Fiなし、届いたら電源を挿すだけの売場カメラ「見えベジカム」のご案内とお申し込み。">\n'
           '<meta property="og:title" content="見えベジカム｜置くだけで、売場がスマホに">\n'
           '<meta property="og:description" content="工事なし・Wi-Fiなし。届いたら電源を挿すだけの売場カメラ。">\n'
           '<meta property="og:url" content="https://mievegi.com/camera.html">\n'
           '<meta property="og:type" content="website">\n'
           '<meta property="og:image" content="https://mievegi.com/ogp.png">\n'
           '<meta name="twitter:card" content="summary_large_image">', s, count=1)
s = re.sub(r'<p class="test">[^<]*</p>\n', '', s, count=1)
# いつもカメラ販売ページとして動かす
rep("const PAGE = /chokubai\\.html$/.test(location.pathname) ? 'chokubai' : 'top';", "const PAGE = 'chokubai';")
rep('<a class="pill" href="chokubai.html">直売所の方へ</a>', '<a class="pill" href="#apply">申し込む</a>')
rep('  <div style="margin-top:6px">お問い合わせ：info@veggiejapan.com</div>', '  <div style="margin-top:6px">お問い合わせ：info@veggiejapan.com</div>\n  <div style="margin-top:8px;font-size:12px"><a href="https://www.veggiejapan.com/tokushoho.html">特定商取引法に基づく表記</a>　<a href="' + PRIVACY + '">プライバシーポリシー</a>　<a href="https://www.instagram.com/mievegi/" target="_blank" rel="noopener">Instagram</a></div>')
rep('<nav><a href="./">売場をみる</a><a href="chokubai.html">直売所の方へ</a></nav>',
    '<nav><a href="./">見えベジ（近日公開）</a><a href="camera.html">見えベジカム</a><a href="https://www.veggiejapan.com/">運営会社</a></nav>')
s = re.sub(r'\n  <div style="margin-top:10px;font-size:12px"><a href="reports.html"[^\n]*</div>', '', s, count=1)
rep('href="./#store-${live.id}"', 'href="#store-${live.id}"')
rep("if (pl) { pl.href = './'; pl.textContent = '売場をみる'; }", "if (pl) { pl.href = '#apply'; pl.textContent = '申し込む'; }")
# お店のページ・店主ページはテスト版のものを使う（見本表示）
s = s.replace('href="hp.html?id=', 'href="' + TEST + 'hp.html?sample=1&id=')
s = s.replace('href="owner.html#', 'href="' + TEST + 'owner.html#')
# お店の写真の小さい写しは、テスト版に置いてあるものを使う
rep("fetch('ph/index.json", "fetch('" + TEST + "ph/index.json")
rep("'ph/' + PH[p]", "'" + TEST + "ph/' + PH[p]")
# テスト用のお店は出さない
rep('  await storyP;\n', '  state.stores = state.stores.filter(st => !st.test);\n  await storyP;\n')
s = s.replace('<!-- このファイルは', '<!-- このファイルは')
s = s.replace('<html lang="ja">', '<!-- このファイルは mievegi-test の tools/build-public.py で index.html から作っています。直接直さないでください。 -->\n<html lang="ja">', 1)
# 人数の計測（Googleアナリティクス。公開用のページだけ）
GA = '''<script async src="https://www.googletagmanager.com/gtag/js?id=G-Q77NX7ZXLL"></script>
<script>window.dataLayer=window.dataLayer||[];function gtag(){dataLayer.push(arguments)}gtag('js',new Date());gtag('config','G-Q77NX7ZXLL');</script>
'''
rep('</head>', GA + '</head>')
rep('プライバシーポリシー</a>　<a href="https://www.instagram.com/mievegi/" target="_blank" rel="noopener">Instagram</a></div>', 'プライバシーポリシー</a>　<a href="https://www.instagram.com/mievegi/" target="_blank" rel="noopener">Instagram</a><br>このサイトでは、利用状況を知るためにGoogleアナリティクスを使っています。</div>')
if 'テスト版' in s.split('<script>')[0]:
    sys.exit('テスト版の表示が残っています')
(out / 'camera.html').write_text(s)
for f in ['japanese-holidays.min.js', 'stores.js', 'tags.js', 'cams.js', 'dev-firebase.js']:
    shutil.copy(root / f, out / f)
(out / 'img' / 'cam').mkdir(parents=True, exist_ok=True)
for f in (root / 'img' / 'cam').iterdir():
    shutil.copy(f, out / 'img' / 'cam' / f.name)
print('camera.html を作りました:', out)
