#!/usr/bin/env bash
set -Eeuo pipefail

# Resolve manager.sh relative to this installer, never the caller's cwd.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
MANAGER_SOURCE="$SCRIPT_DIR/manager.sh"
INSTALL_DIR="/usr/local/lib/insite-openvpn-manager"

[[ $EUID -eq 0 ]] || { echo "Run: sudo bash install.sh"; exit 1; }
[[ -s "$MANAGER_SOURCE" ]] || {
  echo "ERROR: manager.sh not found beside installer: $MANAGER_SOURCE" >&2
  exit 1
}

install -d -m 755 "$INSTALL_DIR"
install -m 750 "$MANAGER_SOURCE" "$INSTALL_DIR/manager.sh"
cat >/usr/local/bin/insite-vpn <<'EOF'
#!/usr/bin/env bash
exec /usr/local/lib/insite-openvpn-manager/manager.sh "$@"
EOF
chmod 750 /usr/local/bin/insite-vpn

[[ -x /usr/local/bin/insite-vpn && -s "$INSTALL_DIR/manager.sh" ]] || {
  echo "ERROR: insiteVpn Manager installation verification failed." >&2
  exit 1
}
echo "Installed and verified. Run: sudo insite-vpn"
