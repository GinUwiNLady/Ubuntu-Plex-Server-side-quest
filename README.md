# Hybrid Edge Media & Storage Server Lab (Ubuntu Surface + Plex + HDHomeRun + QNAP DAS + Tailscale)

Complete architecture runbook, troubleshooting log, and configuration templates for building a low-power home media, live TV DVR, network storage, and dual-VPN (Tailscale + WireGuard) gateway on an **Ubuntu-based Microsoft Surface**.
## Architecture Overview

```mermaid
flowchart TB
    subgraph HomeLAN["Home LAN (192.168.50.0/24)"]
        Router["ASUS RT-BE92U<br>(Primary Router & WireGuard Server)"]
        Tuner["HDHomeRun Flex 4K<br>(192.168.50.50)"]
        Workstation["Windows 11 Workstation<br>(MakeMKV + HandBrakeCLI DVD Pipeline)"]

        subgraph Server["Ubuntu Surface Server (surfaceplex — 192.168.50.10)"]
            Plex["Plex Media Server<br>(Intel Quick Sync /dev/dri)"]
            Samba["Samba SMB Server<br>(Admin RW • Media RO • 500GB Quotas)"]
            Tailscale["Tailscale Gateway (tailscaled)<br>(Exit Node • /32 Tuner • UDP GRO)"]
            Backrest["Backrest + Rclone (Docker)<br>(3-2-1 Backups via Tailscale Serve)"]
            UFW["UFW Firewall + Healthcheck<br>(Weekly ntfy.sh Alerts)"]
        end

        DAS[("QNAP TR-004 11TB USB DAS<br>(/mnt/qnap)")]

        Workstation -- "Encoded MKVs (G:#92;TV)" --> Samba
        Server --- DAS
        Router --- Tuner
        Router --- Server
    end

    subgraph RemoteTailnet["Zero-Trust Tailscale Mesh (100.x.y.z)"]
        AdminDevices["Admin Phone & Laptop<br>(autogroup:admin — Full SSH, SMB, Plex, Tuner)"]
        FamilyDevices["Family Laptops & Phones<br>(group:family — Plex, Read-Only Media, 500GB Quota, Exit Node)"]
    end

    subgraph RemoteSite["Remote Apartment (192.168.60.0/24)"]
        RemoteRouter["ASUS RT-AX3000<br>(VPN Fusion Policy Routing)"]
        DaughterDevices["Daughter's Devices<br>(Routed via WireGuard)"]
        RoommateDevices["Roommates' Devices<br>(Direct Local ISP — Isolated)"]

        DaughterDevices --- RemoteRouter
        RoommateDevices -. "Bypasses VPN" .-> RemoteRouter
    end

    AdminDevices <-- "Encrypted Mesh" --> Tailscale
    FamilyDevices <-- "Encrypted Mesh" --> Tailscale
    RemoteRouter <-- "Site-to-Site WireGuard (10.6.0.0/24)" --> Router
```

## 1. Networking: Remove `bond0`, Prioritize Dock Ethernet & UDP GRO Offload
* Identified the active dock Ethernet interface (`enx*`) via `ip -br a`.
* Configured `/etc/netplan/50-cloud-init.yaml` with `dhcp4: true` and `route-metric: 100` on Ethernet vs. `route-metric: 600` on Wi-Fi.
* Removed stale `bond0` (`sudo ip link delete bond0`) and disabled cloud-init network resets (`/etc/cloud/cloud.cfg.d/99-disable-network-config.cfg`).
* **UDP GRO Forwarding Optimization:** Enabled `rx-udp-gro-forwarding on` and `rx-gro-list off` on the dock Ethernet interface (`enx*`) via `/etc/networkd-dispatcher/routable.d/50-tailscale` to maximize WireGuard exit-node and subnet-router throughput across reboots.

## 2. Live TV & DVR: HDHomeRun Flex 4K + Plex
* Located the tuner (`192.168.50.50`) via `nmap -p 80,5004 --open 192.168.50.0/24` and set a static DHCP reservation on the ASUS RT-BE92U.
* Added the tuner manually in Plex DVR and enabled Intel Quick Sync hardware transcoding (`sudo usermod -aG video,render plex`).

## 3. Storage: QNAP TR-004 USB DAS + Split-Permission Samba & 500 GB Loopback Quotas
* Mounted the 11TB QNAP TR-004 at `/mnt/qnap` and configured multi-tier Samba shares (`smb.conf.example`):
  * **`[QNAP]` (Admin Read/Write):** Mapped to `Z:\` (`\\192.168.50.10\QNAP`) on Windows 11 for DVD ripping and library management. Enforces `force user = plex` and `force group = plex` so all written files inherit `plex:plex` ownership automatically.
  * **`[QNAP-Media]` (Family Read-Only):** Restricted to `read only = yes` so invited family members can browse, stream, and download media safely without risking accidental deletions. Veto files = /Documents/Family/Backups/ hides sensitive personal folders, family quota directories, and backup repositories from read-only media browsers across Windows, macOS, and iOS.
  * **Individual Family Shares (`[Member1]`, `[Member2]` — 500 GB Hard-Capped Loopback Quotas):** Backed by 500 GB sparse `ext4` virtual disk images (`/mnt/qnap/Family/.quotas/*.img`) mounted via `/etc/fstab` (`nofail,x-systemd.requires-mounts-for=/mnt/qnap`). Consumes 0 GB on the host drive until used, isolates family uploads from Plex libraries, and enforces strict per-user capacity limits.

## 4. Dual-VPN Remote Access & Redundancy: Tailscale + Router WireGuard
Combines **Tailscale** as the primary zero-port mesh VPN with an **ASUS RT-BE92U WireGuard Server** (`10.6.0.0/24`) for out-of-band admin redundancy and remote site-to-site router tunneling:

### Primary Mesh VPN: Tailscale (`apt` Native Package)
* Installed Tailscale via the official Ubuntu `apt` repository (`tailscaled`), enabled IPv4/IPv6 forwarding, disabled key expiry on `surfaceplex`, and advertised Exit Node access alongside a single-host `/32` subnet route restricted strictly to the HDHomeRun tuner:
  ```bash
  sudo tailscale up --ssh --advertise-exit-node --advertise-routes=192.168.50.50/32 --advertise-tags=tag:media-server
  ```
* **Zero-Trust ACLs & Automated Tests (`tailscale-acl.example.json`):**
  * Tagged `surfaceplex` as `tag:media-server` and pinned `autoApprovers` exclusively to that tag.
  * Separated **`autogroup:admin`** (SSH `22`, Admin SMB `445`, Plex `32400`, HDHomeRun `80`/`5004`) from **`group:family`** (Plex `32400`, Read-Only/Quota SMB `445`, and Exit Node internet `autogroup:internet:*`).
  * Added built-in ACL `"tests"` assertions to prevent accidental privilege leaks during future policy edits.

### Redundancy & Site-to-Site Backup VPN: ASUS RT-BE92U WireGuard (`10.6.0.0/24`)
* **Out-of-Band Admin Failover:** Provides an independent encrypted WireGuard path (`10.6.0.0/24`) to SSH (`22`), Plex (`32400`), and Samba (`445`) on `surfaceplex` (as well as router management) if Tailscale is ever offline or undergoing maintenance.
* **Remote Router Policy Routing (ASUS VPN Fusion):** Connects a remote ASUS RT-AX3000 (configured on a non-overlapping `192.168.60.0/24` LAN subnet) via **VPN Fusion** policy routing, binding only specific household streaming/laptop MAC addresses to the tunnel while keeping roommates on their direct local ISP.

## 5. Physical Media Ingestion: Automated DVD-to-Plex Pipeline (MakeMKV + HandBrakeCLI + PowerShell)

Streamlined Windows 11 workstation workflow (i5-14600K / RTX 4090) for ripping multi-disc DVD box sets and compressing directly onto the Ubuntu Plex SMB share (`G:\TV`).

* **Lossless Extraction (MakeMKV):** Configured default output to `C:\Users\Public\Videos\DVD_Rips\Raw`, minimum title length `1800` seconds (30 mins) to filter menus/promos while capturing ~45-min episodes and ~90-min TV movies, and preferred language `eng`.
* **Automated Batch Rename & Encode (`dvd-ripping/Rip-To-Plex.ps1`):** Prompts for Season and starting Episode number, previews Plex-compliant naming (`Show Name - SXXEXX.mkv`), and encodes via **HandBrakeCLI** (`HQ 480p30 Surround`, `x264` `Slow`, `RF 19`, `AC3 Passthru`, `Decomb` deinterlacing) straight to `G:\TV`, cleaning up raw `.mkv` files upon completion.
* **Automated Plex Permissions:** Because `smb.conf` enforces `force user = plex`, encoded `.mkv` files dropped onto `G:\TV` index into Plex immediately without manual `chown` commands.

## 6. Server Health & Hardening

Configured host-level firewall rules and an automated audit script (`healthcheck.sh`) to verify service uptime, storage/quota mounts, hardware transcoding, and firewall posture.

### UFW Firewall Configuration
Locked down incoming connections to strictly allow Tailscale VPN traffic (`tailscale0`), subnet routing between `tailscale0` and dock Ethernet (`enxXXXXXXXXXXXX`), trusted LAN services (`192.168.50.0/24`), and WireGuard redundancy (`10.6.0.0/24`):
```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow in on tailscale0 from 100.x.y.1 to any port 22 proto tcp
sudo ufw allow in on tailscale0 to any port 32400 proto tcp
sudo ufw allow in on tailscale0 to any app Samba
sudo ufw route allow in on tailscale0 out on enxXXXXXXXXXXXX
sudo ufw route allow in on enxXXXXXXXXXXXX out on tailscale0
sudo ufw allow from 192.168.50.XX to any port 22 proto tcp
sudo ufw allow from 192.168.50.0/24 to any port 32400 proto tcp
sudo ufw allow from 192.168.50.0/24 to any app Samba
sudo ufw allow from 10.6.0.0/24 to any port 22 proto tcp
sudo ufw allow from 10.6.0.0/24 to any port 32400 proto tcp
sudo ufw allow from 10.6.0.0/24 to any app Samba
sudo ufw enable
```
### SSH Hardening & Intrusion Prevention (`99-hardening.conf` + Fail2Ban)
* **Key-Only Authentication (`/etc/ssh/sshd_config.d/99-hardening.conf`):** Disabled password logins (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`) and root SSH logins (`PermitRootLogin no`) via a cloud-init-safe `sshd_config.d` drop-in, requiring `ed25519` public keys (or Tailscale SSH identity) on LAN (`192.168.50.0/24`) and WireGuard (`10.6.0.0/24`).
* **Brute-Force Protection (`fail2ban`):** Enabled `fail2ban` monitoring `systemd` journal entries for `sshd.service` (`fail2ban-client status sshd`) to automatically ban repeated failed authentication attempts.

### Automated Health & Security Audit (`healthcheck.sh`)
Run `sudo ./healthcheck.sh` anytime (including during active SMB DVD transfers) to verify:
* **Core Services:** `plexmediaserver`, `smbd`, `tailscaled`, `fail2ban`, and the `backrest` Docker container are active.)
* **Networking & Offloads:** Dock Ethernet (`enx*`, metric `100`) holds the primary route, stale `bond0` remains absent, and `rx-udp-gro-forwarding` is persisted via `/etc/networkd-dispatcher/routable.d/50-tailscale`.
* **Storage & Loopback Quotas:** `/mnt/qnap` (`plex:plex`) and individual 500 GB family loopback quota mounts (`/mnt/qnap/Family/*`) are mounted cleanly.
* **Hardware & Tuner:** Intel Quick Sync (`/dev/dri/renderD128`) permissions and HDHomeRun Flex 4K (`192.168.50.50`) reachability.
* **Security & Updates:** UFW default-deny and forwarding rules, Tailscale connection state, and pending `apt` security updates.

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
## 7. Automated 3-2-1 Encrypted Backups: Docker + Backrest + Rclone + Tailscale Serve

Two-stage deduplicated, Zstandard-compressed (`--compression max`), and AES-256 encrypted backup pipeline (`docker/backrest/docker-compose.example.yml`) running in Docker on the Surface internal NVMe SSD while storing heavy repositories and caches on `/mnt/qnap/Backups`:

* **Zero-Exposure HTTPS Web UI (`tailscale serve`):**
  * Container port is bound strictly to `127.0.0.1:9898` (unreachable on the home LAN `192.168.50.0/24` and WireGuard `10.6.0.0/24`).
  * Exposed exclusively over Let's Encrypt HTTPS (`https://surfaceplex.<tailnet>.ts.net`) via `sudo tailscale serve --bg 9898`, restricted to `autogroup:admin` on port `443` in Tailscale ACLs (Tailscale Funnel disabled).
* **Stage 1 — Local Fast Snapshots (`surfaceplex-to-qnap` @ `2:00 AM` Daily):**
  * Backs up `/etc`, `/home/YOUR_USERNAME`, and `/var/lib/plexmediaserver/Library/Application Support/Plex Media Server` (excluding disposable `Cache/**`, `Media/**`, and `Metadata/**`) to `/mnt/qnap/Backups/surfaceplex`.
* **Stage 2 — Off-Site Encrypted Cloud Sync (`qnap-to-gdrive` @ `3:30 AM` Daily):**
  * Uses Restic's native **Rclone** backend (`rclone:gdrive:SurfacePlex-Backups`) to push client-side encrypted chunks of `/backups/surfaceplex`, `/mnt/qnap/Documents`, and `/mnt/qnap/Family` (excluding `/backups/cache/**` and `.quotas/**`) to a 5 TB Google Drive plan for an immutable S3-style vault at \$0 extra cost.
* **Retention Policy:** Keeps **7 daily**, **4 weekly**, and **6 monthly** point-in-time snapshots with automated weekly pruning and monthly integrity checks.
* * **Automated Backup Push Alerts (`ntfy.sh` via Shoutrrr Hooks):**
  * Configured native **Shoutrrr** hooks (`CONDITION_ANY_ERROR` for silent-until-failure alerts, or `CONDITION_SNAPSHOT_END` for completion confirmations) on both backup plans/repositories using:
    ```text
    ntfy://ntfy.sh/YOUR_SECRET_NTFY_TOPIC?title=SurfacePlex+Backup&priority=high&tags=floppy_disk
    ```
  * Custom Go notification payload template:
    ```text
    Plan: {{ .Plan.Id }} | Repo: {{ .Repo.Id }}
    Event: {{ .EventName .Event }}
    {{ if .Error }}Error: {{ .Error }}{{ end }}
    ```

## 8. Dual-UPS Power Protection & Per-Device UFW Lockdown

### Split-UPS Architecture
* **Network Gear (ASUS RT-BE92U + Calix GigaPoint 803G ONT):** Backed by a **TalentCell SL3400 12V DC Mini-UPS (99.9Wh / 4A max)** using `5.5×2.1mm` to `5.5×2.5mm` barrel adapters, providing ~3.5–5 hours of internet uptime without AC inverter losses.
* **Server Stack (Surface Dock 2 + QNAP TR-004 DAS + HDHomeRun FLEX 4K):** Backed by a **Goldenmate 1000VA / 800W LiFePO4 UPS** paired with the Surface's internal battery as a secondary failsafe.

### Automated NUT Shutdown (`nut/*.example`)
Monitors the Goldenmate 1000VA UPS over USB HID (`06da:ffff`, `Phoenixtec/Liebert HID` subdriver) through the Surface Dock 2:
* **Timed Outage Shutdown (`upssched.conf.example`):** Starts a **10-minute (600-second)** countdown on `ONBATT` (avoiding static BMS runtime estimates), sends an `ntfy.sh` push alert, and triggers `upsmon -c fsd` to cleanly stop Plex, unmount `/mnt/qnap`, and power off.
* **Dock USB Persistence:** Uses a `udev` rule (`ATTR{power/autosuspend}="-1"`) and `/etc/tmpfiles.d/nut-common.conf` (`/run/nut`) so USB telemetry survives reboots without hub disconnects.

### Internal Battery Failsafe (`battery-safe-shutdown.sh.example`)
Runs every 30 seconds via root `cron` as a backup guard if internal battery power is ever engaged:
* **On Battery (`Discharging`):** Sends an urgent `ntfy.sh` push alert, stops `plexmediaserver`, runs `sync`, unmounts `/mnt/qnap`, and triggers `shutdown -h now` at 25% battery.
* **Early Power Return:** Waits 15 seconds for QNAP drive spin-up, remounts `/mnt/qnap` before restarting Plex, and sends a recovery push notification.
