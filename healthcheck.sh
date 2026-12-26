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

# 1. Core Services (Plex, Samba, Tailscale, Fail2ban & NUT)
echo -e "\n--- 1. Core Services ---"
for svc in plexmediaserver smbd tailscaled fail2ban nut-server nut-monitor; do
    if systemctl list-unit-files | grep -q "^${svc}.service"; then
        if systemctl is-active --quiet "$svc"; then
            pass "Service '$svc' is active and running."
        else
            fail "Service '$svc' is NOT running!"
        fi
    else
        fail "Service '$svc' is NOT installed!"
    fi
done

if command -v docker &>/dev/null; then
    if docker ps --format '{{.Names}}' | grep -q "^backrest$"; then
        pass "Docker container 'backrest' is running."
    else
        fail "Docker container 'backrest' is NOT running!"
    fi
fi

# 2. Networking (Dock Ethernet Priority & UDP GRO Offload)
echo -e "\n--- 2. Networking ---"

PRIMARY_ROUTE=$(ip route | grep "^default" | sort -k5 -n | head -n1)
DOCK_IFACE=$(echo "$PRIMARY_ROUTE" | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}')

if echo "$PRIMARY_ROUTE" | grep -q "enx"; then
    pass "Primary default route uses Dock Ethernet: $PRIMARY_ROUTE"
else
    warn "Primary default route is NOT using Dock Ethernet (enx*): $PRIMARY_ROUTE"
fi

if [[ -n "$DOCK_IFACE" ]]; then
    GRO_FWD=$(ethtool -k "$DOCK_IFACE" 2>/dev/null | awk '/rx-udp-gro-forwarding:/ {print $2}')
    GRO_LIST=$(ethtool -k "$DOCK_IFACE" 2>/dev/null | awk '/rx-gro-list:/ {print $2}')
    if [[ "$GRO_FWD" == "on" && "$GRO_LIST" == "off" ]]; then
        pass "UDP GRO forwarding optimized on $DOCK_IFACE (fwd: on, list: off)."
    else
        warn "Suboptimal UDP GRO settings on $DOCK_IFACE (fwd: ${GRO_FWD:-unknown}, list: ${GRO_LIST:-unknown})."
    fi
fi

if [[ -x /etc/networkd-dispatcher/routable.d/50-tailscale ]]; then
    pass "Persistent ethtool hook (/etc/networkd-dispatcher/routable.d/50-tailscale) is active."
else
    warn "Missing or non-executable /etc/networkd-dispatcher/routable.d/50-tailscale."
fi

# 3. Storage & Permissions (/mnt/qnap & Family Loopback Quotas)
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

    if [[ -d /mnt/qnap/Family ]]; then
        for user_dir in /mnt/qnap/Family/*; do
            [[ -d "$user_dir" && "$(basename "$user_dir")" != ".quotas" ]] || continue
            if mountpoint -q "$user_dir"; then
                Q_USAGE=$(df -h "$user_dir" | awk 'NR==2 {print $5 " used (" $4 " free)"}')
                pass "$user_dir quota loopback is mounted — $Q_USAGE"
            else
                fail "$user_dir quota loopback is NOT mounted!"
            fi
        done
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
HDHR_IP="192.168.1.67"
if ping -c 1 -W 2 "$HDHR_IP" &>/dev/null; then
    pass "HDHomeRun tuner ($HDHR_IP) is reachable."
else
    warn "HDHomeRun tuner ($HDHR_IP) did not respond to ping."
fi

# 6. Security & Zero-Port Checks
echo -e "\n--- 6. Security & Updates ---"
if command -v ufw &>/dev/null; then
    if grep -q "^ENABLED=yes" /etc/ufw/ufw.conf 2>/dev/null && systemctl is-active --quiet ufw; then
        pass "UFW firewall is active."

        if grep -q '^DEFAULT_INPUT_POLICY="DROP"' /etc/default/ufw 2>/dev/null; then
            pass "UFW default policy denies incoming traffic."
        else
            fail "UFW default incoming policy is NOT set to deny!"
        fi

        if systemctl is-active --quiet tailscaled && [ "$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null)" = "1" ]; then
            pass "UFW active with IP forwarding enabled for Tailscale subnet routing."
        else
            warn "Tailscale service inactive or IP forwarding disabled."
        fi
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

# 7. Power, Internal Battery & Goldenmate UPS Health
echo -e "\n--- 7. Power, Battery & UPS Health ---"
BAT_PATH=$(upower -e | grep -E 'BAT' | head -n 1)
if [ -n "$BAT_PATH" ]; then
    BAT_STATE=$(upower -i "$BAT_PATH" | awk '/state:/ {print $2}')
    BAT_PCT=$(upower -i "$BAT_PATH" | awk '/percentage:/ {print $2}')
    BAT_HEALTH=$(upower -i "$BAT_PATH" | awk '/capacity:/ {printf "%.1f", $2}')
    BAT_HEALTH_INT=$(printf "%.0f" "$BAT_HEALTH")

    if [ "$BAT_STATE" = "discharging" ]; then
        fail "Server is on INTERNAL BATTERY power! (${BAT_PCT} remaining)"
    elif [ "$BAT_HEALTH_INT" -lt 70 ]; then
        warn "Internal battery health degraded: ${BAT_HEALTH}% (${BAT_STATE}, ${BAT_PCT})"
    else
        pass "Surface AC power online (${BAT_STATE}, ${BAT_PCT}); battery health ${BAT_HEALTH}%."
    fi

    upower -i "$BAT_PATH" | awk '
        /state:|percentage:|energy-full:|energy-full-design:|capacity:/ {
            gsub(/^[ \t]+/, "", $0);
            print "       " $0
        }'
else
    warn "No internal battery detected."
fi

UPS_NAME="goldenmate"
UPS_STATUS=$(upsc "$UPS_NAME" ups.status 2>/dev/null)
UPS_CHARGE=$(upsc "$UPS_NAME" battery.charge 2>/dev/null)
UPS_VOLT=$(upsc "$UPS_NAME" battery.voltage 2>/dev/null)

if [ -z "$UPS_STATUS" ]; then
    fail "NUT cannot read '$UPS_NAME' UPS (driver stale or Surface Dock USB disconnected)!"
elif [[ "$UPS_STATUS" != *"OL"* ]]; then
    warn "Goldenmate UPS is NOT on line power: status '$UPS_STATUS' (Charge: ${UPS_CHARGE}%, Voltage: ${UPS_VOLT}V)."
else
    pass "Goldenmate UPS is online ($UPS_STATUS) — Charge: ${UPS_CHARGE}%, Voltage: ${UPS_VOLT}V."
fi

echo -e "\n============================================================"
echo "  Audit Complete"
echo "============================================================"
