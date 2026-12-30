# INSITE OpenVPN Manager

Interactive, safety-first diagnostics and repair menu for an existing Ubuntu VPS.

## Install
```bash
sudo bash install.sh
sudo insite-vpn
```

## Safety
- Keeps SSH TCP/22 untouched.
- Creates timestamped backups before repair/reinstall actions.
- `Repair All` backs up first, then restarts only known, already-active VPS-AUTOSCRIPT/INSITE service units from an explicit allowlist. It never restarts `ssh.service` or `ssh.socket`, and does not rewrite configuration. Active VPN/proxy sessions may briefly disconnect.
- `Reinstall OpenVPN` reinstalls the OpenVPN package through APT and preserves configuration as managed by dpkg.
- `Reinstall All` is intentionally non-destructive until the exact installed service inventory and original installer revision are reviewed. It runs backup + diagnostics only.
- Does not change PAM, firewall, AWS Security Groups, client credentials, certificates, DNS, routing, or custom Python proxy settings automatically.

## Why cautious?
A reported server log showed PAM authentication succeeding before a TCP connection reset. It also showed a Python payload listener forwarding into OpenVPN on loopback. The reset may originate in the payload/proxy layer, so blindly changing OpenVPN keepalive or reinstalling the full VPS stack would be unsafe.

## Requirements
Ubuntu 24.04 / systemd / bash / apt. Root access required.

## Logs and backups
- `/var/log/insite-openvpn-manager.log`
- `/var/backups/insite-openvpn/`

## Important
This is an add-on manager, not a replacement for the upstream VPS installer. Review the actual server configuration and service inventory before performing a destructive full-stack reinstall.
