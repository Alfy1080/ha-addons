# Changelog

## 1.0.0
- Initial release: lightweight Alpine-based WireGuard client add-on for `aarch64` and `amd64`.
- Generates `/etc/wireguard/wg0.conf` from add-on options with no host DNS override.
- Enables IPv4 forwarding, idempotent `POSTROUTING MASQUERADE` and `FORWARD` accept rules per configured LAN interface.
- Clean `SIGTERM`/`SIGINT` teardown of iptables rules and `wg0`.
- Built-in DDNS re-resolution and handshake freshness watchdog with Supervisor restart exit code.
