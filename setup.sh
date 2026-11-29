#!/usr/bin/env bash
set -euo pipefail

echo "=== 1. Disabling cloud-init network resets ==="
echo "network: {config: disabled}" | sudo tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg > /dev/null

echo "=== 2. Removing leftover bond0 interface if present ==="
sudo ip link delete bond0 2>/dev/null || true

echo "=== 3. Granting Plex access to Intel Quick Sync (/dev/dri) ==="
if id "plex" &>/dev/null; then
  sudo usermod -aG video,render plex
  sudo systemctl restart plexmediaserver
fi

echo "=== 4. Installing network discovery & file-sharing tools ==="
sudo apt update && sudo apt install -y nmap hdhomerun-config samba ufw

echo "=== 5. Enabling IP forwarding for Tailscale Exit Node / Subnet Routing ==="
echo 'net.ipv4.ip_forward = 1' | sudo tee /etc/sysctl.d/99-tailscale.conf > /dev/null
echo 'net.ipv6.conf.all.forwarding = 1' | sudo tee -a /etc/sysctl.d/99-tailscale.conf > /dev/null
sudo sysctl -p /etc/sysctl.d/99-tailscale.conf

echo "=== 6. Preventing Surface suspend when lid is closed on dock power ==="
sudo sed -i 's/#HandleLidSwitch=.*/HandleLidSwitch=ignore/; s/#HandleLidSwitchExternalPower=.*/HandleLidSwitchExternalPower=ignore/' /etc/systemd/logind.conf
sudo systemctl restart systemd-logind

echo "=== 7. Configuring UFW firewall rules (Tailscale + Trusted LAN) ==="
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0
sudo ufw allow from 192.168.50.0/24 to any port 22 proto tcp
sudo ufw allow from 192.168.50.0/24 to any port 32400 proto tcp
sudo ufw allow from 192.168.50.0/24 to any app Samba
sudo ufw --force enable

echo "=== 8. Verifying QNAP permissions, Samba config & healthcheck script ==="
if mountpoint -q /mnt/qnap && id "plex" &>/dev/null; then
  sudo chown -R plex:plex /mnt/qnap
fi
sudo testparm -s && sudo systemctl reload smbd

if [[ -f "./healthcheck.sh" ]]; then
  chmod +x ./healthcheck.sh
fi

echo "Setup complete! Review 50-cloud-init.yaml.example and smb.conf.example, then run 'sudo ./healthcheck.sh' to verify."
