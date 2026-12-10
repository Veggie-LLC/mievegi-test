#!/bin/bash
date
ls -la /srv/cam/in | tail -n 6
grep -v 'CONNECT' /var/log/vsftpd.log | tail -n 25 | cut -c1-150
