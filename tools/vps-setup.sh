#!/bin/bash
# 見えベジ カメラ受け取りサーバーの初期設定（Ubuntu 24.04）
# 使い方: curl -fsSL https://veggie-llc.github.io/mievegi-test/tools/vps-setup.sh | sudo bash
set -e
timedatectl set-timezone Asia/Tokyo
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y ufw fail2ban nginx

# カメラ専用の受け取り口（SFTPのみ・/in にだけ書ける）
getent group camup >/dev/null || groupadd camup
id cam >/dev/null 2>&1 || useradd -M -d /in -s /usr/sbin/nologin -g camup cam
mkdir -p /srv/cam/in
chown root:root /srv/cam && chmod 755 /srv/cam
chown cam:camup /srv/cam/in && chmod 755 /srv/cam/in

cat > /etc/ssh/sshd_config.d/50-camup.conf <<'EOF'
Match Group camup
  ChrootDirectory /srv/cam
  ForceCommand internal-sftp
  PasswordAuthentication yes
  AllowTcpForwarding no
  X11Forwarding no
EOF
sshd -t && systemctl restart ssh

ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable
systemctl enable --now fail2ban

echo "OK: 設定が終わりました。次に  passwd cam  でカメラ用のパスワードを決めてください。"
