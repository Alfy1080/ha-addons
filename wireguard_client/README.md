# WireGuard Client Add-on

A lightweight, site-to-site-capable WireGuard VPN client add-on for Home Assistant OS (`aarch64` and `amd64`).

Designed for remote sites behind dynamic IPs or CGNAT: initiates outbound to a WireGuard server, enables IPv4 forwarding + NAT masquerading on LAN interfaces (so remote LAN devices reply without needing static routes on an ISP router), cleans up iptables rules on stop, and includes a built-in DDNS/handshake watchdog.

See [DOCS.md](./DOCS.md) for configuration options and details.
