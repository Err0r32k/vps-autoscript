#!/usr/bin/env bash
set -Eeuo pipefail
[[ $EUID -eq 0 ]] || { echo "Run: sudo bash install.sh"; exit 1; }
install -d -m 755 /usr/local/lib/insite-openvpn-manager
install -m 750 manager.sh /usr/local/lib/insite-openvpn-manager/manager.sh
cat >/usr/local/bin/insite-vpn <<'EOF'
#!/usr/bin/env bash
exec /usr/local/lib/insite-openvpn-manager/manager.sh "$@"
EOF
chmod 750 /usr/local/bin/insite-vpn
echo "Installed. Run: sudo insite-vpn"
