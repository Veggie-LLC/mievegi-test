# 「見えベジ 直売所の方へ」のページ（chokubai.html）を index.html から作る。
# index.html を直したら、このスクリプトを実行してから一緒に保存（コミット）すること。
#   python3 tools/build-chokubai.py
import re, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
s = (root / 'index.html').read_text()
s = s.replace('<title>見えベジ（テスト版）</title>', '<title>見えベジ 直売所の方へ（テスト版）</title>', 1)
s = re.sub(r'<meta name="description" content="[^"]*">',
           '<meta name="description" content="直売所・道の駅の直売コーナーへ。置くだけで、売場がスマホに。工事なし・Wi-Fiなしの売場カメラ「見えベジカム」のご案内とお申し込み。">', s, count=1)
s = s.replace('<html lang="ja">', '<!-- このファイルは tools/build-chokubai.py で index.html から作っています。直接直さないでください。 -->\n<html lang="ja">', 1)
(root / 'chokubai.html').write_text(s)
print('chokubai.html を作りました')
