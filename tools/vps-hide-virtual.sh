#!/bin/bash
# 見本の「山田農園」（架空のお店）を非公開にする。消さないので、管理画面からいつでも戻せる
cd / && runuser -u mvapi -- python3 - <<'PY'
import sys, os; sys.path.insert(0, '/opt/mievegi-api'); sys.dont_write_bytecode = True
import api
os.umask(0o077); api.C = api.opendb(); i = 'godz5aZjvFoLEaaaRqjd'; d = api.rd('directSales', i)
assert d and d.get('name') == '山田農園', 'NOT-FOUND'
d['mievegiPublished'] = False; api.wr('directSales', i, d); api.publish(); print('OK-HIDE')
PY
