#!/bin/bash
date
ls -la /srv/cam/in | tail -n 6
grep -v 'CONNECT' /var/log/vsftpd.log | tail -n 20 | sed -E 's/^.{25}//; s/Client "150.91.247.197", //' | cut -c1-110
