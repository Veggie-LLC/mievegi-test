#!/bin/bash
# 練習で作った「テスト農園」だけを消す（申し込み・お店・専用リンク・カメラの結びつけ・送り先）。名前が合わないものには触らない
cd / && runuser -u mvapi -- python3 - <<'PY'
import sys, os; sys.path.insert(0, '/opt/mievegi-api'); sys.dont_write_bytecode = True
import api
os.umask(0o077); api.C = api.opendb(); N = 'テスト農園'; ids = [i for i, d in api.ls('directSales') if d.get('name') == N]; n = {}
def cut(c, ok):
    for i, d in list(api.ls(c)):
        if ok(i, d): api.rm(c, i); n[c] = n.get(c, 0) + 1
m = api.rd('mievegiCams', 'map') or {}; c = m.get('cams') or {}
if any(i in c for i in ids): m['cams'] = {k: v for k, v in c.items() if k not in ids}; api.wr('mievegiCams', 'map', m); n['cams'] = 1
cut('ownerLinks', lambda i, d: d.get('directSaleId') in ids and d.get('storeName') == N)
cut('cameraApplications', lambda i, d: d.get('shop') == N and '動作確認' in (d.get('name') or ''))
for x in ('mievegiStatus', 'mievegiProfile', 'mievegiTags', 'ownerMail'): cut(x, lambda i, d: i in ids)
cut('directSales', lambda i, d: i in ids)
api.publish(); print('OK-CLEAN', len(ids), n)
PY
