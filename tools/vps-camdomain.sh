#!/bin/bash
# cam.mievegi.com でもカメラの写真を出す（https の証明書に cam.mievegi.com を足す）
set -e
H=cam.mievegi.com
F=/etc/nginx/sites-available/mievegi
grep -q "$H" $F || sed -i "s/server_name _ 133-18-185-156.sslip.io;/server_name _ 133-18-185-156.sslip.io $H;/" $F
nginx -t
certbot --nginx -n --agree-tos -m info@veggiejapan.com --expand --redirect -d 133-18-185-156.sslip.io -d $H
systemctl reload nginx
curl -sI https://$H/cam/014140132/status.json | head -1
echo OK-CAMDOMAIN
