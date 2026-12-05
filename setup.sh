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

echo "=== 4. Installing network, storage, offload & firewall tools ==="
sudo apt update && sudo apt install -y curl ethtool hdhomerun-config nmap samba ufw

echo "=== 5. Installing Tailscale via official Ubuntu apt repository ==="
. /etc/os-release
curl -fsSL "https://tailscale.com{VERSION_CODENAME}.noarmor.gpg" | sudo tee /usr/share/keyrings/tailscale-archive-keyring.gpg >/dev/null
echo "deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://tailscale.com ${VERSION_CODENAME} main" | sudo tee /etc/apt/sources.list.d/tailscale.list >/dev/null
sudo apt update && sudo apt install -y tailscale

echo "=== 6. Enabling IP forwarding & UDP GRO offload for Tailscale Exit Node / Subnet Routing ==="
echo 'net.ipv4.ip_forward = 1' | sudo tee /etc/sysctl.d/99-tailscale.conf > /dev/null
echo 'net.ipv6.conf.all.forwarding = 1' | sudo tee -a /etc/sysctl.d/99-tailscale.conf > /dev/null
sudo sysctl -p /etc/sysctl.d/99-tailscale.conf

DOCK_IFACE=$(ip -o -4 route show default | awk '{print $5}' | head -n1)
if [[ -n "$DOCK_IFACE" ]]; then
  sudo ethtool -K "$DOCK_IFACE" rx-udp-gro-forwarding on rx-gro-list off || true
  if [[ -d /etc/networkd-dispatcher/routable.d ]]; then
    printf '#!/bin/sh\nethtool -K %s rx-udp-gro-forwarding on rx-gro-list off\n' "$DOCK_IFACE" | sudo tee /etc/networkd-dispatcher/routable.d/50-tailscale > /dev/null
    sudo chmod 755 /etc/networkd-dispatcher/routable.d/50-tailscale
  fi
fi

echo "=== 7. Preventing Surface suspend when lid is closed on dock power ==="
sudo sed -i 's/#HandleLidSwitch=.*/HandleLidSwitch=ignore/; s/#HandleLidSwitchExternalPower=.*/HandleLidSwitchExternalPower=ignore/' /etc/systemd/logind.conf
sudo systemctl restart systemd-logind

echo "=== 8. Configuring UFW firewall rules (Tailscale + Trusted LAN + WireGuard Backup) ==="
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0

if [[ -n "$DOCK_IFACE" ]]; then
  sudo ufw route allow in on tailscale0 out on "$DOCK_IFACE"
  sudo ufw route allow in on "$DOCK_IFACE" out on tailscale0
fi

# Trusted Home LAN (192.168.50.0/24)
sudo ufw allow from 192.168.50.0/24 to any port 22 proto tcp
sudo ufw allow from 192.168.50.0/24 to any port 32400 proto tcp
sudo ufw allow from 192.168.50.0/24 to any app Samba

# Out-of-Band Router WireGuard Redundancy & Site-to-Site Tunnel (10.6.0.0/24)
sudo ufw allow from 10.6.0.0/24 to any port 22 proto tcp
sudo ufw allow from 10.6.0.0/24 to any port 32400 proto tcp
sudo ufw allow from 10.6.0.0/24 to any app Samba

sudo ufw --force enable

echo "=== 9. Verifying QNAP permissions, Samba config & healthcheck script ==="
if mountpoint -q /mnt/qnap && id "plex" &>/dev/null; then
  sudo chown -R plex:plex /mnt/qnap
fi
sudo testparm -s && sudo systemctl reload smbd

if [[ -f "./healthcheck.sh" ]]; then
  chmod +x ./healthcheck.sh
fi

echo "Setup complete! Next steps:"
echo "  1. Run: sudo tailscale up --ssh --advertise-exit-node --advertise-routes=192.168.50.50/32 --advertise-tags=tag:media-server"
echo "  2. Review 50-cloud-init.yaml.example, smb.conf.example, and tailscale-acl.example.json"
echo "  3. Run 'sudo ./healthcheck.sh' to verify."
