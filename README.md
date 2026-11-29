# Hybrid Edge Media & Storage Server Lab (Ubuntu Surface + Plex + HDHomeRun + QNAP DAS + Tailscale)

Complete architecture runbook, troubleshooting log, and configuration templates for building a low-power home media, live TV DVR, network storage, and zero-port WireGuard VPN gateway on an **Ubuntu-based Microsoft Surface**.

## 1. Networking: Remove `bond0` & Prioritize Dock Ethernet
* Identified the active dock Ethernet interface (`enx*`) via `ip -br a`.
* Configured `/etc/netplan/50-cloud-init.yaml` with `dhcp4: true` and `route-metric: 100` on Ethernet vs. `route-metric: 600` on Wi-Fi.
* Removed stale `bond0` (`sudo ip link delete bond0`) and disabled cloud-init network resets (`/etc/cloud/cloud.cfg.d/99-disable-network-config.cfg`).

## 2. Live TV & DVR: HDHomeRun Flex 4K + Plex
* Located the tuner (`192.168.50.67`) via `nmap -p 80,5004 --open 192.168.50.0/24` and set a static DHCP reservation on the ASUS RT-BE92U.
* Added the tuner manually in Plex DVR and enabled Intel Quick Sync hardware transcoding (`sudo usermod -aG video,render plex`).

## 3. Storage: QNAP TR-004 USB DAS + Samba (SMB)
* Mounted the 11TB QNAP TR-004 at `/mnt/qnap` and configured a `[QNAP]` SMB share (`smb.conf.example`) mapped to `Z:\` (`\\192.168.50.194\QNAP`) on Windows 11.

## 4. Zero-Port Remote Access: Tailscale Exit Node & Subnet Router
* Installed Tailscale via Snap (`sudo snap install tailscale`), enabled IPv4/IPv6 forwarding, and advertised `surfaceplex` as an Exit Node and Subnet Router (`sudo tailscale up --advertise-exit-node --advertise-routes=192.168.50.0/24`).

## 5. Physical Media Ingestion: Automated DVD-to-Plex Pipeline (MakeMKV + HandBrakeCLI + PowerShell)

Streamlined Windows 11 workstation workflow (i5-14600K / RTX 4090) for ripping multi-disc DVD box sets and compressing directly onto the Ubuntu Plex SMB share (`G:\TV`).

- **Lossless Extraction (MakeMKV):** Configured default output to `C:\Users\Public\Videos\DVD_Rips\Raw`, minimum title length `1800` seconds (30 mins) to filter menus/promos while capturing ~45-min episodes and ~90-min TV movies, and preferred language `eng`.
- **Automated Batch Rename & Encode (`dvd-ripping/Rip-To-Plex.ps1`):** Prompts for Season and starting Episode number, previews Plex-compliant naming (`Show Name - SXXEXX.mkv`), and encodes via **HandBrakeCLI** (`HQ 480p30 Surround`, `x264` `Slow`, `RF 19`, `AC3 Passthru`, `Decomb` deinterlacing) straight to `G:\TV`, cleaning up raw `.mkv` files upon completion.
- **Plex Permissions on QNAP Storage:** Verified `plex:plex` ownership (`sudo chown -R plex:plex /mnt/qnap`) so SMB transfers index immediately in Plex.
## 6. Server Health & Zero-Port Hardening

Configured host-level firewall rules and an automated audit script (`healthcheck.sh`) to verify service uptime, storage integrity, hardware transcoding, and zero-exposure security.

### UFW Firewall Configuration
Locked down incoming connections to strictly allow Tailscale VPN traffic (`tailscale0`) and trusted LAN services (`192.168.50.0/24`):
```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0
sudo ufw allow from 192.168.50.0/24 to any port 22 proto tcp
sudo ufw allow from 192.168.50.0/24 to any port 32400 proto tcp
sudo ufw allow from 192.168.50.0/24 to any app Samba
sudo ufw enable
```

### Automated Health & Security Audit (`healthcheck.sh`)
Run `sudo ./healthcheck.sh` anytime (including during active SMB DVD transfers) to verify:
- **Core Services:** `plexmediaserver`, `smbd`, and `snap.tailscale.tailscaled` are active.
- **Networking:** Dock Ethernet (`enx*`, metric `100`) holds the primary route and stale `bond0` remains absent.
- **Storage & Permissions:** `/mnt/qnap` is mounted with `plex:plex` ownership (enforced automatically on SMB writes via `force user = plex`).
- **Hardware & Tuner:** Intel Quick Sync (`/dev/dri/renderD128`) permissions and HDHomeRun Flex 4K (`192.168.50.67`) reachability.
- **Security & Updates:** UFW status, Tailscale connection state, and pending `apt` security updates.
