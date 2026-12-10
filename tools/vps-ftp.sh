#!/bin/bash
# カメラがFTP(ポート22)で送ってくるので、22番でFTPを受ける（管理用SSHは2222番へ移す）
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get install -y vsftpd

# SSHは2222番へ（管理はコンソールで行うので通常は使わない）
cat > /etc/ssh/sshd_config.d/10-port.conf <<'EOF'
Port 2222
EOF
mkdir -p /etc/systemd/system/ssh.socket.d
cat > /etc/systemd/system/ssh.socket.d/override.conf <<'EOF'
[Socket]
ListenStream=
ListenStream=0.0.0.0:2222
ListenStream=[::]:2222
EOF
systemctl daemon-reload
systemctl restart ssh.socket || true
systemctl restart ssh

grep -qx /usr/sbin/nologin /etc/shells || echo /usr/sbin/nologin >> /etc/shells
echo cam > /etc/vsftpd.userlist
IP=$(hostname -I | awk '{print $1}')
cat > /etc/vsftpd.conf <<EOF
listen=YES
listen_port=22
listen_ipv6=NO
anonymous_enable=NO
local_enable=YES
write_enable=YES
local_umask=022
chroot_local_user=YES
local_root=/srv/cam
allow_writeable_chroot=NO
userlist_enable=YES
userlist_deny=NO
userlist_file=/etc/vsftpd.userlist
pasv_enable=YES
pasv_min_port=40000
pasv_max_port=40010
pasv_address=$IP
connect_from_port_20=YES
xferlog_enable=YES
xferlog_file=/var/log/vsftpd.log
pam_service_name=vsftpd
seccomp_sandbox=NO
EOF
systemctl enable vsftpd
systemctl restart vsftpd

ufw allow 2222/tcp
ufw allow 20/tcp
ufw allow 40000:40010/tcp
ufw reload
echo "OK-FTP"
systemctl --no-pager --lines=0 status vsftpd ssh
