#!/bin/bash
# 日本語などがそのまま入ったアドレスも取りに行けるようにする
set -e
python3 - <<'PY'
p='/opt/mievegi/mirror.py'
s=open(p).read()
a="    req = urllib.request.Request(url, data=data, headers=h)"
if 'safe=' not in s:
    s=s.replace(a,"    url = urllib.parse.quote(url, safe=\":/%?=&~+@!$',;()*[]#\")\n"+a)
open(p,'w').write(s)
PY
python3 /opt/mievegi/mirror.py
head -c 300 /var/www/mievegi/cam/aws/index.json; echo
echo OK-FIX
