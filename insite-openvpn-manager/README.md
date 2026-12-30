# INSITE OpenVPN Manager

Interactive, safety-first diagnostics and repair menu for an existing Ubuntu VPS.

## How to open the menus

Connect to the VPS over SSH, then run:

```bash
menu
```

This opens the main VPS menu. Select a protocol from the displayed list
to open its submenu and manage that protocol's accounts.

To open the separate INSITE diagnostics and repair menu, run:

```bash
sudo insite-vpn
```

If the command is not found, install the manager from the repository:

```bash
cd /root/vps-autoscript
sudo bash setup.sh repair
```

## Manage it

The protocol submenus provide account actions:

- Create account or trial account
- Renew or delete an account
- Check login / online sessions
- View the member list
- Configure or review quota and connection/device limits
- Lock or unlock an account
- Kick active sessions
- Review expired accounts

### Service status indicators

- 🟢 **Green** — the service is running and its configured ports are listening.
- 🟠 **Amber** — the service is only partly available (for example, the process is running but one or more expected ports are not listening).
- 🔴 **Red** — the service is stopped, failed, or unavailable.

These indicators describe local service/process and listening-port health;
they do not guarantee that a client can connect through an external
firewall, cloud security group, DNS provider, or mobile carrier.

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
