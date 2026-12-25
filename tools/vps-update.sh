#!/bin/bash
# まとめて更新：保存の仕組み → 早送り → 見張り（途中で失敗しても、今動いているものは止めない）
B=https://raw.githubusercontent.com/veggie-llc/mievegi-test/main/tools
D=$(mktemp -d); cd $D
for f in ${*:-vps-data vps-api vps-day vps-watch}; do
  curl -fsS -o $f.sh "$B/$f.sh?$(date +%s)" && bash -n $f.sh || { echo "NG-GET $f"; continue; }
  if bash $f.sh > $f.log 2>&1; then echo "== $f: $(tail -1 $f.log)"; else echo "== $f NG"; tail -8 $f.log; fi
done
grep -hs "mail" vps-watch.log
systemctl is-active mievegi-api mievegi-data mievegi-day mievegi-thumbs mievegi-watch mievegi-views.timer nginx
systemctl is-enabled mievegi-api mievegi-data mievegi-day mievegi-thumbs mievegi-watch
systemctl --failed --no-legend; systemctl list-timers --no-pager --no-legend; free -m; df -h /
echo OK-UPDATE
