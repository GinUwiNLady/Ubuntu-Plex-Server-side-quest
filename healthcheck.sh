#!/usr/bin/env bash
# Health & Security Audit Script for Ubuntu Surface Plex + QNAP + Tailscale Lab

GREEN="\e[32m"
RED="\e[31m"
YELLOW="\e[33m"
RESET="\e[0m"

pass() { echo -e "${GREEN}[PASS]${RESET} $1"; }
fail() { echo -e "${RED}[FAIL]${RESET} $1"; }
warn() { echo -e "${YELLOW}[WARN]${RESET} $1"; }

echo "============================================================"
echo "  Ubuntu Surface Plex & Storage Server Health Check"
echo "============================================================"

# 1. Core Services (Plex, Samba, Tailscale)
echo -e "\n--- 1. Core Services ---"
for svc in plexmediaserver smbd tailscaled snap.tailscale.tailscaled; do
    if systemctl list-unit-files | grep -q "^${svc}.service"; then
        if systemctl is-active --quiet "$svc"; then
            pass "Service '$svc' is active and running."
        else
            fail "Service '$svc' is NOT running!"
        fi
    fi
done

# 2. Networking (Dock Ethernet Priority & Stale bond0 Check)
echo -e "\n--- 2. Networking ---"
if ip link show bond0 &>/dev/null; then
    fail "Stale 'bond0' interface still exists."
else
    pass "No stale 'bond0' interface detected."
fi

PRIMARY_ROUTE=$(ip route | grep "^default" | sort -k5 -n | head -n1)
if echo "$PRIMARY_ROUTE" | grep -q "enx"; then
    pass "Primary default route uses Dock Ethernet: $PRIMARY_ROUTE"
else
    warn "Primary default route is NOT using Dock Ethernet (enx*): $PRIMARY_ROUTE"
fi

# 3. Storage & Permissions (/mnt/qnap)
echo -e "\n--- 3. QNAP DAS Storage ---"
if mountpoint -q /mnt/qnap; then
    USAGE=$(df -h /mnt/qnap | awk 'NR==2 {print $5 " used (" $4 " free)"}')
    pass "/mnt/qnap is mounted — $USAGE"
    
    OWNER=$(stat -c "%U:%G" /mnt/qnap)
    if [[ "$OWNER" == "plex:plex" ]]; then
        pass "/mnt/qnap ownership is $OWNER"
    else
        warn "/mnt/qnap ownership is $OWNER (expected plex:plex)"
    fi
else
    fail "/mnt/qnap is NOT mounted!"
fi

# 4. Intel Quick Sync Hardware Transcoding
echo -e "\n--- 4. Hardware Transcoding ---"
if id -nG plex | grep -qw "video" && id -nG plex | grep -qw "render"; then
    pass "'plex' user belongs to 'video' and 'render' groups."
else
    fail "'plex' user is missing 'video' or 'render' group membership."
fi

if [[ -e /dev/dri/renderD128 ]]; then
    pass "Intel Quick Sync render device (/dev/dri/renderD128) is present."
else
    warn "/dev/dri/renderD128 not found — hardware transcoding may fall back to CPU."
fi

# 5. Live TV Tuner (HDHomeRun Flex 4K)
echo -e "\n--- 5. Live TV Tuner ---"
HDHR_IP="192.168.50.67"
if ping -c 1 -W 2 "$HDHR_IP" &>/dev/null; then
    pass "HDHomeRun tuner ($HDHR_IP) is reachable."
else
    warn "HDHomeRun tuner ($HDHR_IP) did not respond to ping."
fi

# 6. Security & Zero-Port Checks
echo -e "\n--- 6. Security & Updates ---"
if command -v ufw &>/dev/null; then
    if ufw status | grep -q "Status: active"; then
        pass "UFW firewall is active."
    else
        fail "UFW firewall is INACTIVE!"
    fi
else
    warn "UFW is not installed."
fi

if tailscale status &>/dev/null; then
    pass "Tailscale is connected."
else
    fail "Tailscale is disconnected or requires authentication."
fi

UPDATES=$(apt-get -s upgrade 2>/dev/null | grep -P '^\d+ upgraded' | awk '{print $1}')
if [[ -n "$UPDATES" && "$UPDATES" -gt 0 ]]; then
    warn "$UPDATES package update(s) available via apt."
else
    pass "System packages are up to date."
fi

echo -e "\n============================================================"
echo "  Audit Complete"
echo "============================================================"
