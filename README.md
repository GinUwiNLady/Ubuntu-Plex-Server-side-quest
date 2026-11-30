# Hybrid Edge Media & Storage Server Lab (Ubuntu Surface + Plex + HDHomeRun + QNAP DAS + Tailscale)

Complete architecture runbook, troubleshooting log, and configuration templates for building a low-power home media, live TV DVR, network storage, and zero-port WireGuard VPN gateway on an **Ubuntu-based Microsoft Surface**.

## 1. Networking: Remove `bond0`, Prioritize Dock Ethernet & UDP GRO Offload
* Identified the active dock Ethernet interface (`enx*`) via `ip -br a`.
* Configured `/etc/netplan/50-cloud-init.yaml` with `dhcp4: true` and `route-metric: 100` on Ethernet vs. `route-metric: 600` on Wi-Fi.
* Removed stale `bond0` (`sudo ip link delete bond0`) and disabled cloud-init network resets (`/etc/cloud/cloud.cfg.d/99-disable-network-config.cfg`).
* **UDP GRO Forwarding Optimization:** Enabled `rx-udp-gro-forwarding on` and `rx-gro-list off` on the dock Ethernet interface (`enx*`) via `/etc/networkd-dispatcher/routable.d/50-tailscale` to maximize WireGuard exit-node and subnet-router throughput across reboots.

## 2. Live TV & DVR: HDHomeRun Flex 4K + Plex
* Located the tuner (`192.168.50.67`) via `nmap -p 80,5004 --open 192.168.50.0/24` and set a static DHCP reservation on the ASUS RT-BE92U.
* Added the tuner manually in Plex DVR and enabled Intel Quick Sync hardware transcoding (`sudo usermod -aG video,render plex`).

## 3. Storage: QNAP TR-004 USB DAS + Split-Permission Samba (SMB)
* Mounted the 11TB QNAP TR-004 at `/mnt/qnap` and configured split Samba shares (`smb.conf.example`):
  * **`[QNAP]` (Admin Read/Write):** Mapped to `Z:\` (`\\192.168.50.194\QNAP`) on Windows 11 for DVD ripping and library management. Enforces `force user = plex` and `force group = plex` so all written files inherit `plex:plex` ownership automatically.
  * **`[QNAP-Media]` (Family Read-Only):** Restricted to `read only = yes` for a dedicated `familymedia` account so invited Tailscale members can browse and download media safely without risking accidental deletions.

## 4. Zero-Port Remote Access: Tailscale Exit Node, Subnet Router & SSH
* Installed Tailscale via Snap (`sudo snap install tailscale`), enabled IPv4/IPv6 forwarding, disabled key expiry on `surfaceplex`, and advertised Exit Node access alongside a single-host `/32` subnet route restricted strictly to the HDHomeRun tuner:
  ```bash
  sudo tailscale up --ssh --advertise-exit-node --advertise-routes=192.168.50.67/32
  ```
* **Zero-Trust ACLs & Automated Tests (`tailscale-acl.example.json`):**
  * Tagged `surfaceplex` as `tag:media-server` and pinned `autoApprovers` exclusively to that tag.
  * Separated **`autogroup:admin`** (SSH `22`, Admin SMB `445`, Plex `32400`, HDHomeRun `80`/`5004`) from **`group:family`** (Plex `32400`, Read-Only SMB `445`, and Exit Node internet `autogroup:internet:*`).
  * Added built-in ACL `"tests"` assertions to prevent accidental privilege leaks during future policy edits.

## 5. Physical Media Ingestion: Automated DVD-to-Plex Pipeline (MakeMKV + HandBrakeCLI + PowerShell)

Streamlined Windows 11 workstation workflow (i5-14600K / RTX 4090) for ripping multi-disc DVD box sets and compressing directly onto the Ubuntu Plex SMB share (`G:\TV`).

* **Lossless Extraction (MakeMKV):** Configured default output to `C:\Users\Public\Videos\DVD_Rips\Raw`, minimum title length `1800` seconds (30 mins) to filter menus/promos while capturing ~45-min episodes and ~90-min TV movies, and preferred language `eng`.
* **Automated Batch Rename & Encode (`dvd-ripping/Rip-To-Plex.ps1`):** Prompts for Season and starting Episode number, previews Plex-compliant naming (`Show Name - SXXEXX.mkv`), and encodes via **HandBrakeCLI** (`HQ 480p30 Surround`, `x264` `Slow`, `RF 19`, `AC3 Passthru`, `Decomb` deinterlacing) straight to `G:\TV`, cleaning up raw `.mkv` files upon completion.
* **Automated Plex Permissions:** Because `smb.conf` enforces `force user = plex`, encoded `.mkv` files dropped onto `G:\TV` index into Plex immediately without manual `chown` commands.

## 6. Server Health & Zero-Port Hardening

Configured host-level firewall rules and an automated audit script (`healthcheck.sh`) to verify service uptime, storage integrity, hardware transcoding, and zero-exposure security.

### UFW Firewall Configuration
Locked down incoming connections to strictly allow Tailscale VPN traffic (`tailscale0`), subnet routing between `tailscale0` and dock Ethernet (`enxc89665f34d1a`), and trusted LAN services (`192.168.50.0/24`):
```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0
sudo ufw route allow in on tailscale0 out on enxc89665f34d1a
sudo ufw route allow in on enxc89665f34d1a out on tailscale0
sudo ufw allow from 192.168.50.0/24 to any port 22 proto tcp
sudo ufw allow from 192.168.50.0/24 to any port 32400 proto tcp
sudo ufw allow from 192.168.50.0/24 to any app Samba
sudo ufw enable
```

### Automated Health & Security Audit (`healthcheck.sh`)
Run `sudo ./healthcheck.sh` anytime (including during active SMB DVD transfers) to verify:
* **Core Services:** `plexmediaserver`, `smbd`, and `snap.tailscale.tailscaled` are active.
* **Networking:** Dock Ethernet (`enx*`, metric `100`) holds the primary route and stale `bond0` remains absent.
* **Storage & Permissions:** `/mnt/qnap` is mounted with `plex:plex` ownership (enforced automatically on SMB writes via `force user = plex`).
* **Hardware & Tuner:** Intel Quick Sync (`/dev/dri/renderD128`) permissions and HDHomeRun Flex 4K (`192.168.50.67`) reachability.
* **Security & Updates:** UFW status, Tailscale connection state, and pending `apt` security updates.

### Automated Weekly Push Alerts (`alert-healthcheck.sh.example`)
Scheduled via root `cron` (`0 9 * * 0`) to run `healthcheck.sh` every Sunday at 9:00 AM and push an alert via **ntfy.sh** only if a `[FAIL]` or `[WARN]` condition is detected:

```bash
#!/usr/bin/env bash
# Weekly Automated Push Alert Wrapper for healthcheck.sh via ntfy.sh
# Usage:
#   1. Copy to alert-healthcheck.sh and replace YOUR_SECRET_NTFY_TOPIC & YOUR_USERNAME
#   2. chmod +x alert-healthcheck.sh
#   3. Schedule via root cron (sudo crontab -e):
#      0 9 * * 0 /home/YOUR_USERNAME/alert-healthcheck.sh

TOPIC="YOUR_SECRET_NTFY_TOPIC"
OUTPUT=\$(/home/YOUR_USERNAME/healthcheck.sh | sed -r "s/\x1B\[[0-9;]*[mK]//g")

if echo "\$OUTPUT" | grep -qE "\[FAIL\]|\[WARN\]"; then
    curl -s \
      -H "Title: ServerPlex Health Alert" \
      -H "Priority: high" \
      -H "Tags: warning,server" \
      -d "\$OUTPUT" \
      "https://ntfy.sh\$TOPIC" > /dev/null
fi
```
