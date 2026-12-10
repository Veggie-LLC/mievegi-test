#!/bin/bash
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get install -y certbot python3-certbot-nginx
H=133-18-185-156.sslip.io
sed -i "s/server_name _;/server_name _ $H;/" /etc/nginx/sites-available/mievegi
nginx -t && systemctl reload nginx
certbot --nginx -d $H --non-interactive --agree-tos -m info@veggiejapan.com --no-eff-email --redirect
systemctl list-timers | grep -i certbot || true
curl -sI https://$H/cam/014140132/latest.jpg | head -n 6
echo OK-HTTPS
