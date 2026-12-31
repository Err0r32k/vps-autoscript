#!/usr/bin/env bash
# Safe per-file updater for Err0r32K/vps-autoscript.
# Backups are created before any tracked file is replaced or removed.
set -Eeuo pipefail
IFS=$'\n\t'

LIB_DIR="${VPS_AUTOSCRIPT_LIB_DIR:-/usr/local/lib/vps-autoscript}"

# Restore a deleted Web Panel unit during updates, including no-op updates.
# A dangling enablement symlink is evidence the operator wanted it enabled.
repair_web_panel_unit() {
  local restart="${1:-0}"
  local unit="vps-autoscript-web-panel"
  local unit_file="/etc/systemd/system/${unit}.service"
  local wants_link="/etc/systemd/system/multi-user.target.wants/${unit}.service"
  local enable_intent=0
  [[ -L "$wants_link" ]] && enable_intent=1
  if command -v systemctl >/dev/null 2>&1; then
    systemctl is-enabled --quiet "$unit" 2>/dev/null && enable_intent=1 || true
  else
    return 0
  fi
  [[ -s "$LIB_DIR/web_panel.py" ]] || return 0

  if [[ ! -f "$unit_file" ]]; then
    install -d /etc/systemd/system
    cat > "$unit_file" <<EOF
[Unit]
Description=unified-vps-panel web panel (HTTPS 2083)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$LIB_DIR
ExecStart=/usr/bin/python3 $LIB_DIR/web_panel.py serve
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    log "Restored missing systemd unit: $unit_file"
  fi

  if (( enable_intent )); then
    systemctl enable --now "$unit" || die "Could not enable/start Web Panel; inspect journalctl -u $unit"
    if (( restart )); then
      systemctl restart "$unit" || die "Could not restart Web Panel; inspect journalctl -u $unit"
    fi
  fi
}
REPO_URL="https://github.com/Err0r32k/vps-autoscript.git"
BRANCH="main"
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$ROOT"

log() { printf '[UPDATE] %s\n' "$*"; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root: bash update.sh"
command -v git >/dev/null 2>&1 || die "git is required"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "This directory is not a Git repository"
[[ "$(git remote get-url origin 2>/dev/null || true)" == "$REPO_URL" ]] || die "Unexpected origin URL; refusing to update this directory"
git fetch --prune origin "$BRANCH" || die "Could not fetch origin/$BRANCH"
REMOTE="origin/$BRANCH"
git rev-parse --verify "$REMOTE^{commit}" >/dev/null 2>&1 || die "Remote branch $REMOTE is unavailable"

LOCAL="$(git rev-parse HEAD)"
TARGET="$(git rev-parse "$REMOTE")"
# Repair a missing unit even when the repository itself is already current.
repair_web_panel_unit 0
if [[ "$LOCAL" == "$TARGET" ]] && [[ -z "$(git status --porcelain)" ]]; then
  log "Already up to date ($TARGET)"
  exit 0
fi

# Include both local modifications and every path changed between local HEAD
# and the fetched target. This also backs up locally-added tracked files.
mapfile -t PATHS < <(
  {
    git diff --name-only -z HEAD --
    git diff --cached --name-only -z HEAD --
    git diff --name-only -z HEAD "$REMOTE" --
  } | tr '\0' '\n' | sed '/^$/d' | sort -u
)

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_ROOT="$ROOT/.update-backups/$STAMP"
mkdir -p "$BACKUP_ROOT"
if (("${#PATHS[@]}" == 0)); then
  log "No tracked files need replacement."
else
  mkdir -p "$BACKUP_ROOT"
  log "Backing up ${#PATHS[@]} changed tracked path(s) to $BACKUP_ROOT"
  for rel in "${PATHS[@]}"; do
    # Reject absolute paths and traversal from repository root.
    [[ "$rel" != /* && "$rel" != *".."* ]] || die "Unsafe path reported by git: $rel"
    src="$ROOT/$rel"
    if [[ -e "$src" || -L "$src" ]]; then
      dest="$BACKUP_ROOT/$rel"
      mkdir -p "$(dirname "$dest")"
      cp -a -- "$src" "$dest" || die "Backup failed for $rel"
      # Keep a convenient adjacent .back copy without ever overwriting one.
      adjacent="$src.back"
      if [[ -e "$adjacent" || -L "$adjacent" ]]; then
        preserved="$adjacent.$STAMP"
        n=1
        while [[ -e "$preserved" || -L "$preserved" ]]; do
          preserved="$adjacent.$STAMP.$n"
          ((n+=1))
        done
        mv -- "$adjacent" "$preserved" || die "Could not preserve existing backup for $rel"
      fi
      cp -a -- "$src" "$adjacent" || die "Could not create adjacent backup for $rel"
      log "Backed up: $rel"
    fi
  done
fi

# Refuse to proceed if backup directory creation/copy did not complete.
git reset --hard "$TARGET" || die "Git checkout failed. Backups are retained; inspect repository status before retrying."

# Deploy only the project's Python service components to the installed library.
# Each live file is backed up before replacement; no installer or account
# migration is run here. Syntax is checked before the atomic rename.
FILES=(
  manage.py
  ssh_ws_proxy.py
  telegram_bot.py
  udp53_mux.py
  ssh_payload_proxy.py
  socks5_proxy.py
  openvpn_dns.py
  web_panel.py
)
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
for name in "${FILES[@]}"; do
  source_file="$ROOT/$name"
  [[ -s "$source_file" ]] || die "Required component missing from repository checkout: $name. Update stopped; existing installed files were left unchanged."
  case "$name" in
    *.py) python3 -m py_compile "$source_file" || die "Python validation failed: $name" ;;
  esac
  mkdir -p "$LIB_DIR"
  live="$LIB_DIR/$name"
  if [[ -e "$live" || -L "$live" ]]; then
    install_backup="$BACKUP_ROOT/installed/$name"
    mkdir -p "$(dirname "$install_backup")"
    cp -a -- "$live" "$install_backup" || die "Installed-file backup failed: $name"
    adjacent="$live.back"
    if [[ -e "$adjacent" || -L "$adjacent" ]]; then
      preserved="$adjacent.$STAMP"
      n=1
      while [[ -e "$preserved" || -L "$preserved" ]]; do
        preserved="$adjacent.$STAMP.$n"
        ((n+=1))
      done
      mv -- "$adjacent" "$preserved" || die "Could not preserve existing .back for $name"
    fi
    cp -a -- "$live" "$adjacent" || die "Could not create .back for $name"
  fi
  tmp="$LIB_DIR/.$name.update.$"
  install -m 755 "$source_file" "$tmp" || die "Could not stage $name"
  if [[ "$name" == "manage.py" ]]; then
    python3 -m py_compile "$tmp" || { rm -f "$tmp"; die "Installed manager syntax check failed"; }
  fi
  mv -f -- "$tmp" "$live" || die "Could not activate $name"
  log "Installed component: $name"
done

# Restart the panel on updated code; preserve an explicit operator disable.
repair_web_panel_unit 1

log "Updated successfully: $LOCAL -> $TARGET"
log "No installer was run and no VPN account/configuration data was intentionally changed."
log "Review: git status --short"
