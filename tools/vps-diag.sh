#!/bin/bash
usermod -d /srv/cam cam
useradd -M -d /srv/cam -s /usr/sbin/nologin -g camup ftest 2>/dev/null
echo 'ftest:Ft3st0nly9x' | chpasswd
grep -qx ftest /etc/vsftpd.userlist || echo ftest >> /etc/vsftpd.userlist
echo hello > /tmp/t.txt
curl -sS -v --max-time 15 -T /tmp/t.txt ftp://127.0.0.1:22/in/t.txt -u ftest:Ft3st0nly9x 2>&1 | grep -E '^[<>]' | cut -c1-100 | tail -n 16
ls -la /srv/cam/in
sed -i '/^ftest$/d' /etc/vsftpd.userlist; userdel ftest; rm -f /srv/cam/in/t.txt
echo DONE
