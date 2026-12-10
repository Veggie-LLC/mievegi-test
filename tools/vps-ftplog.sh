#!/bin/bash
grep -q '^log_ftp_protocol' /etc/vsftpd.conf || printf 'log_ftp_protocol=YES\ndual_log_enable=YES\n' >> /etc/vsftpd.conf
systemctl restart vsftpd && echo OK-LOG
