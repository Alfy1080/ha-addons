#!/usr/bin/env bash
set -euo pipefail

OPTIONS_FILE="/data/options.json"
WG_IFACE="wg0"
WG_CONF="/etc/wireguard/${WG_IFACE}.conf"
MAX_FAILURES=3

log() {
    echo "[$(date -u '+%Y-%m-%dT%H:%M:%SZ')] $*"
}

if [[ ! -f "${OPTIONS_FILE}" ]]; then
    log "ERROR: Options file not found at ${OPTIONS_FILE}"
    exit 1
fi

INTERFACE_ADDRESS="$(jq -r '.interface_address // ""' "${OPTIONS_FILE}")"
PRIVATE_KEY="$(jq -r '.private_key // ""' "${OPTIONS_FILE}")"
PEER_PUBLIC_KEY="$(jq -r '.peer_public_key // ""' "${OPTIONS_FILE}")"
PRESHARED_KEY="$(jq -r '.preshared_key // ""' "${OPTIONS_FILE}")"
ENDPOINT="$(jq -r '.endpoint // ""' "${OPTIONS_FILE}")"
ALLOWED_IPS_CSV="$(jq -r '(.allowed_ips // []) | map(select(length > 0)) | join(", ")' "${OPTIONS_FILE}")"
PERSISTENT_KEEPALIVE="$(jq -r '.persistent_keepalive // 25' "${OPTIONS_FILE}")"
WATCHDOG_INTERVAL="$(jq -r '.watchdog_interval // 30' "${OPTIONS_FILE}")"
HANDSHAKE_TIMEOUT="$(jq -r '.handshake_timeout // 180' "${OPTIONS_FILE}")"

mapfile -t MASQ_IFACES < <(jq -r '(.masquerade_interfaces // [])[] | select(length > 0)' "${OPTIONS_FILE}")

for required_var in INTERFACE_ADDRESS PRIVATE_KEY PEER_PUBLIC_KEY ENDPOINT ALLOWED_IPS_CSV; do
    if [[ -z "${!required_var}" ]]; then
        log "ERROR: Required option ${required_var} is empty."
        exit 1
    fi
done

if [[ "${ALLOWED_IPS_CSV}" == *"0.0.0.0/0"* ]] || [[ "${ALLOWED_IPS_CSV}" == *"::/0"* ]]; then
    log "WARNING: Full-tunnel AllowedIPs detected (${ALLOWED_IPS_CSV}). General internet traffic will route through the VPN peer."
fi

# Resolve endpoint host:port helper for watchdog re-resolution
ENDPOINT_HOST="${ENDPOINT%:*}"
ENDPOINT_PORT="${ENDPOINT##*:}"

resolve_endpoint() {
    local host="$1"
    local ip=""
    # If already an IPv4 address, return as-is
    if [[ "${host}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "${host}"
        return 0
    fi
    ip="$(dig +short +time=3 +tries=2 A "${host}" 2>/dev/null | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | head -n1 || true)"
    echo "${ip}"
}

ADDED_MASQ_IFACES=()

cleanup() {
    local exit_code="${1:-0}"
    log "Shutting down WireGuard client (${WG_IFACE})..."

    for iface in "${ADDED_MASQ_IFACES[@]}"; do
        iptables -t nat -D POSTROUTING -o "${iface}" -j MASQUERADE 2>/dev/null || true
        iptables -D FORWARD -i "${WG_IFACE}" -o "${iface}" -j ACCEPT 2>/dev/null || true
        iptables -D FORWARD -i "${iface}" -o "${WG_IFACE}" -j ACCEPT 2>/dev/null || true
        log "Removed NAT/FORWARD rules for interface ${iface}"
    done

    if ip link show "${WG_IFACE}" >/dev/null 2>&1; then
        wg-quick down "${WG_IFACE}" >/dev/null 2>&1 || ip link delete "${WG_IFACE}" 2>/dev/null || true
        log "Brought down ${WG_IFACE}"
    fi

    rm -f "${WG_CONF}"
    exit "${exit_code}"
}

trap 'cleanup 0' SIGTERM SIGINT

# Generate WireGuard config (no DNS option so host /etc/resolv.conf stays intact)
mkdir -p /etc/wireguard
chmod 700 /etc/wireguard

{
    echo "[Interface]"
    echo "Address = ${INTERFACE_ADDRESS}"
    echo "PrivateKey = ${PRIVATE_KEY}"
    echo ""
    echo "[Peer]"
    echo "PublicKey = ${PEER_PUBLIC_KEY}"
    if [[ -n "${PRESHARED_KEY}" ]]; then
        echo "PresharedKey = ${PRESHARED_KEY}"
    fi
    echo "Endpoint = ${ENDPOINT}"
    echo "AllowedIPs = ${ALLOWED_IPS_CSV}"
    if [[ "${PERSISTENT_KEEPALIVE}" -gt 0 ]]; then
        echo "PersistentKeepalive = ${PERSISTENT_KEEPALIVE}"
    fi
} > "${WG_CONF}"
chmod 600 "${WG_CONF}"

# Clean up stale interface from any ungraceful stop
if ip link show "${WG_IFACE}" >/dev/null 2>&1; then
    log "Removing stale ${WG_IFACE} interface..."
    wg-quick down "${WG_IFACE}" >/dev/null 2>&1 || ip link delete "${WG_IFACE}" 2>/dev/null || true
fi

# Ensure IPv4 forwarding is enabled for site-to-site routing
CURRENT_FWD="$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo 0)"
if [[ "${CURRENT_FWD}" == "1" ]]; then
    log "net.ipv4.ip_forward is already enabled (1)."
else
    log "Enabling net.ipv4.ip_forward=1..."
    if ! sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1; then
        log "WARNING: Could not set net.ipv4.ip_forward=1 (read-only /proc/sys). Site-to-site forwarding requires net.ipv4.ip_forward=1 on the host."
    fi
fi

# Bring up tunnel
log "Starting WireGuard interface ${WG_IFACE} -> ${ENDPOINT} (AllowedIPs: ${ALLOWED_IPS_CSV})..."
wg-quick up "${WG_IFACE}"

# Apply NAT masquerade & explicit FORWARD rules (required on HAOS due to Docker's FORWARD DROP policy)
for iface in "${MASQ_IFACES[@]}"; do
    if ip link show "${iface}" >/dev/null 2>&1; then
        if ! iptables -t nat -C POSTROUTING -o "${iface}" -j MASQUERADE 2>/dev/null; then
            iptables -t nat -A POSTROUTING -o "${iface}" -j MASQUERADE
        fi
        if ! iptables -C FORWARD -i "${WG_IFACE}" -o "${iface}" -j ACCEPT 2>/dev/null; then
            iptables -I FORWARD 1 -i "${WG_IFACE}" -o "${iface}" -j ACCEPT
        fi
        if ! iptables -C FORWARD -i "${iface}" -o "${WG_IFACE}" -j ACCEPT 2>/dev/null; then
            iptables -I FORWARD 1 -i "${iface}" -o "${WG_IFACE}" -j ACCEPT
        fi
        ADDED_MASQ_IFACES+=("${iface}")
        log "Configured NAT MASQUERADE and FORWARD rules on ${iface}"
    else
        log "Skipping interface ${iface} (not present on host)"
    fi
done

LAST_RESOLVED_IP="$(resolve_endpoint "${ENDPOINT_HOST}")"
log "Initial endpoint resolution: ${ENDPOINT_HOST} -> ${LAST_RESOLVED_IP:-unresolved}"
log "WireGuard client started successfully. Watchdog interval=${WATCHDOG_INTERVAL}s, handshake_timeout=${HANDSHAKE_TIMEOUT}s."

SLEEP_PID=""
interruptible_sleep() {
    sleep "$1" &
    SLEEP_PID=$!
    wait "${SLEEP_PID}" || true
    SLEEP_PID=""
}

# Re-bind trap so sleep child is killed cleanly on shutdown
on_signal() {
    if [[ -n "${SLEEP_PID}" ]]; then
        kill "${SLEEP_PID}" 2>/dev/null || true
    fi
    cleanup 0
}
trap on_signal SIGTERM SIGINT

FAIL_COUNT=0
# Initial grace period for first handshake
interruptible_sleep 15

# Log initial tunnel state
wg show "${WG_IFACE}" || true

while true; do
    NOW="$(date +%s)"
    LATEST_HS="$(wg show "${WG_IFACE}" latest-handshakes 2>/dev/null | awk -v pk="${PEER_PUBLIC_KEY}" '$1 == pk {print $2}')"
    LATEST_HS="${LATEST_HS:-0}"

    CURRENT_IP="$(resolve_endpoint "${ENDPOINT_HOST}")"
    if [[ -n "${CURRENT_IP}" ]] && [[ "${CURRENT_IP}" != "${LAST_RESOLVED_IP}" ]]; then
        log "DDNS change detected: ${ENDPOINT_HOST} changed from ${LAST_RESOLVED_IP:-unknown} to ${CURRENT_IP}. Updating peer endpoint..."
        wg set "${WG_IFACE}" peer "${PEER_PUBLIC_KEY}" endpoint "${CURRENT_IP}:${ENDPOINT_PORT}" || true
        LAST_RESOLVED_IP="${CURRENT_IP}"
    fi

    HS_AGE=$((NOW - LATEST_HS))
    if [[ "${LATEST_HS}" -eq 0 ]] || [[ "${HS_AGE}" -gt "${HANDSHAKE_TIMEOUT}" ]]; then
        FAIL_COUNT=$((FAIL_COUNT + 1))
        if [[ "${LATEST_HS}" -eq 0 ]]; then
            log "WARNING: No WireGuard handshake yet (attempt ${FAIL_COUNT}/${MAX_FAILURES}). Re-applying endpoint ${ENDPOINT}..."
        else
            log "WARNING: Stale WireGuard handshake (${HS_AGE}s > ${HANDSHAKE_TIMEOUT}s, attempt ${FAIL_COUNT}/${MAX_FAILURES}). Re-applying endpoint ${ENDPOINT}..."
        fi
        TARGET_EP="${ENDPOINT}"
        if [[ -n "${CURRENT_IP}" ]]; then
            TARGET_EP="${CURRENT_IP}:${ENDPOINT_PORT}"
        fi
        wg set "${WG_IFACE}" peer "${PEER_PUBLIC_KEY}" endpoint "${TARGET_EP}" || true

        if [[ "${FAIL_COUNT}" -ge "${MAX_FAILURES}" ]]; then
            log "ERROR: Tunnel failed to recover after ${MAX_FAILURES} consecutive checks. Exiting non-zero for Supervisor watchdog restart."
            cleanup 1
        fi
    else
        if [[ "${FAIL_COUNT}" -gt 0 ]]; then
            log "INFO: WireGuard handshake recovered (age=${HS_AGE}s)."
        fi
        FAIL_COUNT=0
    fi

    interruptible_sleep "${WATCHDOG_INTERVAL}"
done
