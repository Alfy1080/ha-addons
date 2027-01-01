# WireGuard Client Documentation

## Configuration Options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `interface_address` | `str` | *(required)* | Tunnel address for this client, e.g., `10.10.20.2/32`. |
| `private_key` | `password` | *(required)* | Client's WireGuard private key (base64). |
| `peer_public_key` | `str` | *(required)* | Server's WireGuard public key (base64). |
| `preshared_key` | `password` | *(optional)* | Optional WireGuard preshared key (base64). |
| `endpoint` | `str` | *(required)* | Server endpoint as `host:port`, e.g., `vpn.example.com:51820`. |
| `allowed_ips` | `[str]` | `["10.10.20.0/24", "192.168.31.0/24", "192.168.30.0/24"]` | Subnets routed through the tunnel. Avoid `0.0.0.0/0` for split-tunnel site-to-site setups. |
| `persistent_keepalive` | `int` | `25` | Keepalive interval in seconds (`0` to disable). |
| `masquerade_interfaces` | `[str]` | `["end0", "wlan0"]` | Host interfaces where NAT `MASQUERADE` and `FORWARD` accept rules are applied for site-to-site LAN access. |
| `watchdog_interval` | `int` | `30` | Seconds between handshake freshness and DDNS IP checks. |
| `handshake_timeout` | `int` | `180` | Max seconds since the last handshake before re-resolving the endpoint. After 3 consecutive failures, the add-on exits non-zero so Supervisor Watchdog restarts it. |

## Notes
- Enable **Start on boot** and **Watchdog** in the add-on settings.
- `DNS` is intentionally not configured on `wg0` so Home Assistant's host DNS resolver stays untouched.
- On `SIGTERM`/`SIGINT`, all added `MASQUERADE` and `FORWARD` iptables rules are removed and `wg0` is brought down cleanly.
