#!/usr/bin/env bash
# INSITE OpenVPN Manager — primary entrypoint for the complete VPS stack.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
INSTALLER="$ROOT/install.sh"
MANAGER_INSTALLER="$ROOT/insite-openvpn-manager/install.sh"

need_root() {
  if [[ $EUID -ne 0 ]]; then
    echo "Run as root: sudo bash setup.sh"
    exit 1
  fi
}

install_manager() {
  [[ -s "$MANAGER_INSTALLER" ]] || {
    echo "INSITE manager installer not found: $MANAGER_INSTALLER" >&2
    exit 1
  }
  bash "$MANAGER_INSTALLER"
}

run_full_install() {
  [[ -s "$INSTALLER" ]] || {
    echo "Core VPS installer not found: $INSTALLER" >&2
    exit 1
  }
  # Preserve all arguments (for example --domain / --email) for the
  # existing, full-featured VPS-AUTOSCRIPT installer.
  bash "$INSTALLER" "$@"
  install_manager
}

case "${1:-}" in
  install)
    need_root
    shift
    run_full_install "$@"
    ;;
  repair|manager)
    need_root
    install_manager
    exec /usr/local/bin/insite-vpn
    ;;
  menu)
    need_root
    exec /usr/local/bin/insite-vpn
    ;;
  --help|-h)
    cat <<'HELP'
INSITE primary installer

  sudo bash setup.sh             Interactive setup menu
  sudo bash setup.sh install     Install/refresh the complete VPS stack + INSITE
  sudo bash setup.sh repair      Install/update INSITE manager and open its menu
  sudo bash setup.sh menu        Open INSITE manager

The original install.sh remains the full VPS stack installer.
SSH TCP/22 and existing VPS-AUTOSCRIPT services/configuration are retained.
HELP
    ;;
  "")
    need_root
    echo "========================================"
    echo "       INSITE VPS INSTALLER"
    echo "========================================"
    echo " 1. Install / refresh complete VPS stack + INSITE Manager"
    echo " 2. Open INSITE Manager (repair / diagnostics)"
    echo " 0. Exit"
    echo "========================================"
    read -r -p "Select menu: " choice
    case "$choice" in
      1) run_full_install ;;
      2) install_manager; exec /usr/local/bin/insite-vpn ;;
      0) exit 0 ;;
      *) echo "Invalid selection."; exit 2 ;;
    esac
    ;;
  *)
    echo "Unknown option: $1" >&2
    echo "Run: sudo bash setup.sh --help" >&2
    exit 2
    ;;
esac
