#!/bin/bash
# ラプラスの写真を取りに行くのは 6時〜21時30分だけ・2分ごとにする（AWS側の負担を減らす）
set -e
python3 - <<'PY'
p='/opt/mievegi/mirror.py'
s=open(p).read()
a="    lk = open('/tmp/mievegi-mirror.lock', 'w')"
if 'HOURS' not in s:
    s=s.replace(a,"    hm = time.localtime().tm_hour * 60 + time.localtime().tm_min\n    if hm < 6 * 60 or hm > 21 * 60 + 30:\n        return  # HOURS: 夜は取りに行かない（どの直売所も営業時間外）\n"+a)
open(p,'w').write(s)
PY
sed -i 's/^OnUnitActiveSec=60/OnUnitActiveSec=120/' /etc/systemd/system/mievegi-mirror.timer
systemctl daemon-reload
systemctl restart mievegi-mirror.timer
grep -n "HOURS" /opt/mievegi/mirror.py
grep -n OnUnitActiveSec /etc/systemd/system/mievegi-mirror.timer
echo OK-HOURS
