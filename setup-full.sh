#!/usr/bin/env bash
# insiteVpn OpenVPN Manager — primary entrypoint for the complete VPS stack.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# Public install entrypoint: route through the canonical insiteinstall bootstrap.
if [[ "${INSITE_INSTALL_INTERNAL:-0}" != "1" && "${1:-}" == "install" ]]; then
  [[ -s "$ROOT/insiteinstall.sh" ]] || {
    echo "ERROR: canonical installer missing: $ROOT/insiteinstall.sh" >&2
    exit 1
  }
  exec bash "$ROOT/insiteinstall.sh" "$@"
fi
INSTALLER="$ROOT/install.sh"
MANAGER_INSTALLER="$ROOT/insite-openvpn-manager/install.sh"
CONFIG_FILE="${VPS_AUTOSCRIPT_CONFIG:-}"
if [[ -z "$CONFIG_FILE" && -s /etc/vps-autoscript/configsetup.config ]]; then
  CONFIG_FILE="/etc/vps-autoscript/configsetup.config"
fi
[[ -n "$CONFIG_FILE" ]] || CONFIG_FILE="$ROOT/configsetup.config"
[[ -s "$CONFIG_FILE" ]] || { echo "ERROR: required config file missing: $CONFIG_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$CONFIG_FILE"
for key in Vpndomian vpnname powerby usergit reponame sriptkeyname; do
  [[ -n "${!key:-}" ]] || { echo "ERROR: configsetup.config missing value: $key" >&2; exit 1; }
done
[[ "$usergit" =~ ^[A-Za-z0-9-]+$ && "$reponame" =~ ^[A-Za-z0-9_.-]+$ ]] || {
  echo "ERROR: invalid usergit/reponame in configsetup.config" >&2; exit 1;
}
REPO_RAW="https://raw.githubusercontent.com/$usergit/$reponame/main"


# Recover missing/empty installer components from the repository.
# Never create fake placeholders for executable code.
ensure_source_file() {
  local rel="$1" dest="$ROOT/$1" tmp
  if [[ -s "$dest" ]]; then return 0; fi
  command -v curl >/dev/null 2>&1 || {
    echo "ERROR: $rel is missing and curl is unavailable; cannot recover it." >&2
    exit 1
  }
  mkdir -p "$(dirname "$dest")"
  tmp="$(mktemp "$(dirname "$dest")/.recover.XXXXXX")"
  if ! curl --fail --location --silent --show-error --retry 3 --retry-all-errors \
      "$REPO_RAW/$rel" -o "$tmp" || [[ ! -s "$tmp" ]]; then
    rm -f "$tmp"
    echo "ERROR: $rel is missing and recovery from GitHub failed; no placeholder was installed." >&2
    exit 1
  fi
  case "$rel" in
    *.sh) bash -n "$tmp" || { rm -f "$tmp"; echo "ERROR: recovered $rel failed syntax validation." >&2; exit 1; } ;;
  esac
  install -m 755 "$tmp" "$dest"
  rm -f "$tmp"
  echo "Recovered missing component: $rel"
}

need_root() {
  if [[ $EUID -ne 0 ]]; then
    echo "Run as root: sudo bash setup.sh"
    exit 1
  fi
}

install_manager() {
  ensure_source_file "insite-openvpn-manager/install.sh"
  ensure_source_file "insite-openvpn-manager/manager.sh"
  [[ -s "$MANAGER_INSTALLER" ]] || {
    echo "ERROR: required manager installer missing: $MANAGER_INSTALLER" >&2
    exit 1
  }
  [[ -s "$ROOT/insite-openvpn-manager/manager.sh" ]] || {
    echo "ERROR: required manager.sh missing or empty." >&2
    exit 1
  }
  bash "$MANAGER_INSTALLER"
  [[ -x /usr/local/bin/insite-vpn ]] || {
    echo "insiteVpn Manager installation check failed: /usr/local/bin/insite-vpn is missing or not executable." >&2
    exit 1
  }
  [[ -s /usr/local/lib/insite-openvpn-manager/manager.sh ]] || {
    echo "insiteVpn Manager installation check failed: manager.sh is missing or empty." >&2
    exit 1
  }

  # Integrate insiteVpn into the existing VPS-AUTOSCRIPT main menu.
  # Keep this patch idempotent and apply it after core installation,
  # so the core installer's pinned component checks remain intact.
  python3 - <<'PY'
import os
import shutil
import sys
import tempfile

candidates = [
    shutil.which("menu"),
    "/usr/local/lib/vps-autoscript/manage.py",
    "/usr/local/sbin/menu",
]
menu_path = next((os.path.realpath(p) for p in candidates
                  if p and os.path.isfile(os.path.realpath(p))), None)
if not menu_path:
    raise SystemExit("ERROR: core menu not found; refusing to report success or continue.")

with open(menu_path, encoding="utf-8") as f:
    source = f.read()

helper = r'''def _insite_manager_menu(state):
    """Open insiteVpn Manager as a child menu, then return here on exit."""
    executable = shutil.which("insite-vpn")
    if not executable:
        print(_warn("\n  insiteVpn Manager is not installed."))
        print(_dim("  Run the insiteVpn setup repair command to install it."))
        _pause()
        return
    try:
        subprocess.run([executable], check=False)
    except OSError as exc:
        print(_bad(f"  Could not open insiteVpn Manager: {exc}"))
        _pause()


'''
if '("insiteVpn Manager", "repair · diagnose · status"' not in source:
    anchor = "def interactive(state):\n    menus = ["
    if anchor not in source:
        raise SystemExit("ERROR: main menu anchor not found; refusing to modify menu.")
    if "def _insite_manager_menu(state):" not in source:
        source = source.replace(anchor, helper + anchor, 1)
    row = '''        ("Auto Reboot", "6h · 12h · 24h · 30d",
         lambda: _auto_reboot_menu(state)),
    ]'''
    new_row = '''        ("Auto Reboot", "6h · 12h · 24h · 30d",
         lambda: _auto_reboot_menu(state)),
        ("insiteVpn Manager", "repair · diagnose · status",
         lambda: _insite_manager_menu(state)),
    ]'''
    if row not in source:
        raise SystemExit("ERROR: Auto Reboot menu row not found; refusing partial integration.")
    source = source.replace(row, new_row, 1)

# Validate the complete patched source before touching the live manager.
compile(source, menu_path, "exec")
mode = os.stat(menu_path).st_mode & 0o777
backup = menu_path + ".pre-insite-integration.bak"
if not os.path.exists(backup):
    shutil.copy2(menu_path, backup)
fd, tmp = tempfile.mkstemp(prefix=".manage.py.", suffix=".new",
                           dir=os.path.dirname(menu_path))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(source)
    os.chmod(tmp, mode)
    with open(tmp, "rb") as f:
        compile(f.read(), tmp, "exec")
    os.replace(tmp, menu_path)
    with open(menu_path, "rb") as f:
        compile(f.read(), menu_path, "exec")
except Exception:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    if os.path.isfile(backup):
        shutil.copy2(backup, menu_path)
    raise
print("Main menu integration check: OK — insiteVpn Manager; Python syntax verified")
PY

  command -v menu >/dev/null 2>&1 || {
    echo "ERROR: menu command missing after core installation." >&2
    exit 1
  }
  bash -n "$ROOT/insite-openvpn-manager/manager.sh" || {
    echo "ERROR: manager.sh has a shell syntax error." >&2
    exit 1
  }
  echo "insiteVpn Manager installation check: OK"
}

run_full_install() {
  if [[ "${INSITE_INSTALL_INTERNAL:-0}" != "1" ]]; then
    exec bash "$ROOT/insiteinstall.sh" install "$@"
  fi
  ensure_source_file "install.sh"
  ensure_source_file "insite-openvpn-manager/install.sh"
  ensure_source_file "insite-openvpn-manager/manager.sh"
  [[ -s "$INSTALLER" ]] || {
    echo "Core VPS installer not found: $INSTALLER" >&2
    exit 1
  }
  # Preserve all arguments (for example --domain / --email) for the
  # existing, full-featured VPS-AUTOSCRIPT installer.
  [[ -s "$INSTALLER" ]] || { echo "ERROR: install.sh missing or empty." >&2; exit 1; }
  [[ -s "$MANAGER_INSTALLER" ]] || { echo "ERROR: manager installer missing or empty." >&2; exit 1; }
  [[ -s "$ROOT/insite-openvpn-manager/manager.sh" ]] || { echo "ERROR: manager.sh missing or empty." >&2; exit 1; }
  INSITE_INSTALL_INTERNAL=1 bash "$INSTALLER" "$@"
  install_manager
}

case "${1:-}" in
  install)
    need_root
    shift
    [[ -s "$CONFIG_FILE" ]] || { echo "ERROR: configsetup.config is required." >&2; exit 1; }
    run_full_install "$@"
    ;;
  repair|manager)
    need_root
    install_manager
    exec /usr/local/bin/insite-vpn
    ;;
  update)
    need_root
    if [[ -d "$ROOT/.git" ]]; then
      git -C "$ROOT" pull --ff-only "https://github.com/$usergit/$reponame.git" main
    else
      echo "Project is not a git checkout: $ROOT" >&2
      exit 1
    fi
    INSITE_INSTALL_INTERNAL=1 bash "$INSTALLER"
    install_manager
    echo "Update completed. Run: menu"
    ;;
  menu)
    need_root
    exec /usr/local/bin/insite-vpn
    ;;
  --help|-h)
    cat <<'HELP'
insiteVpn primary installer

  sudo bash setup.sh             Interactive setup menu
  sudo bash setup.sh install     Install/refresh the complete VPS stack + insiteVpn
  sudo bash setup.sh repair      Install/update insiteVpn manager and open its menu
  sudo bash setup.sh update      Update VPS stack + Web Panel + insiteVpn Manager
  sudo bash setup.sh menu        Open insiteVpn manager

The original install.sh remains the full VPS stack installer.
SSH TCP/22 and existing VPS-AUTOSCRIPT services/configuration are retained.
HELP
    ;;
  "")
    need_root
    clear
    echo "========================================"
    echo "       insiteVpn VPS INSTALLER"
    echo "========================================"
    echo " 1. Install / continue setup and verify all stages"
    echo " 2. Open insiteVpn Manager (repair / diagnostics)"
    echo " 0. Exit"
    echo "========================================"
    read -r -p "Select menu: " choice
    case "$choice" in
      1)
        run_full_install
        clear
        echo "========================================"
        echo "       insiteVpn INSTALL SUCCESSFUL"
        echo "========================================"
        echo "Completed: core installer (19 stages) + manager + menu checks"
        echo "All required files and commands verified."
        echo "Press Enter to reboot VPS now (Ctrl+C to cancel)."
        read -r _ </dev/tty
        systemctl reboot
        ;;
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
