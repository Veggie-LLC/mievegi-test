#!/bin/bash
# カメラがSFTPで届くようになった後の仕上げ：FTP(vsftpd)を止めて、SSHを22番と2222番で待つ
set -e
systemctl disable --now vsftpd || true
cat > /etc/ssh/sshd_config.d/10-port.conf <<'X'
Port 22
Port 2222
X
cat > /etc/systemd/system/ssh.socket.d/override.conf <<'X'
[Socket]
ListenStream=
ListenStream=0.0.0.0:22
ListenStream=[::]:22
ListenStream=0.0.0.0:2222
ListenStream=[::]:2222
X
cat > /etc/fail2ban/jail.d/sshd-ports.local <<'X'
[sshd]
enabled = true
port = 22,2222
X
sshd -t
systemctl daemon-reload
systemctl restart ssh.socket || true
systemctl restart ssh
systemctl restart fail2ban
ufw delete allow 20/tcp || true
ufw delete allow 40000:40010/tcp || true
ufw reload
echo OK-SFTP
ss -ltnp | grep -E ':(21|22|2222) '
