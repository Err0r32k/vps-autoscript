#!/usr/bin/env bash
set -Eeuo pipefail

CONFIG_FILE="${VPS_AUTOSCRIPT_CONFIG:-/etc/vps-autoscript/configsetup.config}"
[[ -s "$CONFIG_FILE" ]] || CONFIG_FILE="/root/vps-autoscript/configsetup.config"
if [[ -s "$CONFIG_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
fi
APP="${vpnname:-insitevpn} Manager · ${powerby:-ArmX1337}"
BACKUP_ROOT="/var/backups/insite-openvpn"
LOG="/var/log/insite-openvpn-manager.log"
SSH_PORT=22

log(){ printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG"; }
pause(){ read -r -p "Press Enter to continue... " _; }
need_root(){ [[ $EUID -eq 0 ]] || { echo "Run with sudo/root."; exit 1; }; }
confirm(){ local a; read -r -p "$1 [yes/NO]: " a; [[ "$a" == "yes" ]]; }
backup(){
  local stamp dest
  stamp="$(date +%Y%m%d-%H%M%S)"; dest="$BACKUP_ROOT/$stamp"
  install -d -m 700 "$dest"
  for p in /etc/openvpn /etc/pam.d /etc/vps-autoscript /opt/ws-tunnel /etc/systemd/system; do
    [[ -e "$p" ]] && cp -a --parents "$p" "$dest/" 2>/dev/null || true
  done
  ss -lntup > "$dest/listening-ports.txt" 2>&1 || true
  systemctl list-units --type=service --all > "$dest/services.txt" 2>&1 || true
  chmod -R go-rwx "$dest"
  echo "$dest" | tee "$BACKUP_ROOT/LATEST"
  log "Backup created: $dest"
}
diagnose(){
  echo "===== OS / NETWORK ====="; . /etc/os-release; echo "$PRETTY_NAME"
  ip -brief address || true
  echo "===== LISTENERS ====="; ss -lntup | grep -E ':(22|80|443|1194|1080|2083)\b' || true
  echo "===== WEB PANEL ====="; systemctl --no-pager --full status vps-autoscript-web-panel 2>&1 | head -24 || true
  echo "===== WEB PANEL LISTENER ====="; ss -lntp | grep -E ':2083\b' || true
  echo "===== OPENVPN SERVICES ====="; systemctl list-units --type=service --all | grep -i openvpn || true
  echo "===== OPENVPN PROCESSES ====="; pgrep -a openvpn || true
  echo "===== AUTH / KEEPALIVE SETTINGS ====="
  grep -RniE '^(port|proto|plugin|keepalive|ping |ping-restart|persist-key|persist-tun|server |auth-user-pass-verify|verify-client-cert)' /etc/openvpn 2>/dev/null | head -100 || true
  echo "===== PAM LASTLOG REFERENCES ====="; grep -Rni 'pam_lastlog.so' /etc/pam.d 2>/dev/null || true
  echo "===== RECENT LOGS ====="; journalctl --since '45 minutes ago' --no-pager 2>/dev/null | grep -iE 'openvpn|connection reset|TLS Error|AUTH_FAILED|inactivity|ping-restart|pam_lastlog' | tail -100 || true
  echo "===== PROXY-LIKE SERVICES ====="; systemctl list-units --type=service --all | grep -Ei 'ws|websocket|proxy|payload|python|danted' || true
}
valid_configs(){
  local found=0 f
  while IFS= read -r -d '' f; do
    found=1
    echo "--- $f"
    if command -v openvpn >/dev/null 2>&1; then
      openvpn --config "$f" --test-crypto >/dev/null 2>&1 || {
        echo "Note: crypto test not applicable to every server config."
      }
    fi
  done < <(find /etc/openvpn -type f \( -name '*.conf' -o -name '*.ovpn' \) -print0 2>/dev/null)
  (( found == 1 )) || echo "No OpenVPN config files found under /etc/openvpn."
}
repair_all(){
  cat <<'TXT'
Repair All will back up the current configuration, then restart only
known INSITE/VPS-AUTOSCRIPT services that are already active.
SSH / ssh.socket, networking, firewall and AWS settings are never restarted
or changed. Active VPN/proxy sessions may briefly disconnect.
TXT
  confirm "Continue with Repair All?" || return
  backup

  if command -v openvpn >/dev/null 2>&1; then
    valid_configs
  else
    echo "OpenVPN binary not found; continuing with other detected services."
  fi

  # Explicit allowlist from the supported VPS-AUTOSCRIPT stack.
  # Never include ssh.service or ssh.socket: preserve the management path.
  local units=(
    dropbear haproxy nginx xray ssh-ws ovpn-ws
    vps-autoscript-ssh-payload vps-autoscript-stunnel
    vps-autoscript-udpgw@7100 vps-autoscript-udpgw@7200
    vps-autoscript-udpgw@7300 vps-autoscript-nat vps-autoscript-tc
    openvpn-server@server-tcp openvpn-server@server-udp
    vps-autoscript-openvpn-dns danted vps-autoscript-proxy
    vnstat fail2ban chrony haveged cron
    vps-autoscript-hysteria vps-autoscript-udp53
    vps-autoscript-enforce.timer vps-autoscript-session-watch
    vps-autoscript-web-panel
    vps-autoscript-prune.timer vps-autoscript-autobackup.timer
  )
  local u restarted=0 failed=0
  for u in "${units[@]}"; do
    if systemctl is-active --quiet "$u"; then
      log "Restarting $u"
      if systemctl restart "$u"; then
        ((restarted+=1))
        echo "OK      $u"
      else
        ((failed+=1))
        echo "FAILED  $u"
        log "WARNING: restart failed for $u"
      fi
    fi
  done
  # If the panel is enabled but currently inactive, restart starts it.
  # A deliberately disabled panel remains untouched.
  if systemctl is-enabled --quiet vps-autoscript-web-panel 2>/dev/null \
      && ! systemctl is-active --quiet vps-autoscript-web-panel; then
    log "Starting enabled but inactive Web Panel"
    if systemctl restart vps-autoscript-web-panel \
        && systemctl is-active --quiet vps-autoscript-web-panel; then
      ((restarted+=1))
      echo "OK      vps-autoscript-web-panel"
    else
      ((failed+=1))
      echo "FAILED  vps-autoscript-web-panel"
    fi
  fi
  echo
  echo "Restarted: $restarted  Failed: $failed"
  echo "SSH port 22 was not restarted or modified."
  log "Repair All completed: restarted=$restarted failed=$failed"
}

repair_openvpn(){
  confirm "Backup then restart detected OpenVPN service(s)?" || return
  backup
  mapfile -t units < <(systemctl list-units --type=service --all --no-legend | awk 'tolower($1) ~ /openvpn/ {print $1}')
  (("${#units[@]}")) || { echo "No OpenVPN units detected."; return; }
  for u in "${units[@]}"; do systemctl restart "$u" || true; systemctl --no-pager status "$u" | head -18 || true; done
}
reinstall_openvpn(){
  echo "This reinstalls the OpenVPN package only. Existing /etc/openvpn configuration is preserved by apt."
  echo "It does not rebuild your custom Python payload/proxy or recreate client profiles."
  confirm "Create backup and run apt-get install --reinstall openvpn?" || return
  backup
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install --reinstall -y openvpn
  log "OpenVPN package reinstall completed. Configurations were not intentionally replaced."
}
reinstall_all(){
  cat <<'TXT'
Reinstall All is intentionally guarded:
The exact service inventory and original installer revision have not been verified.
A blind reinstall could remove panel, proxy, PAM, client accounts, certificates or routing.
This option therefore runs a full diagnostic and backup first, then stops for review.
TXT
  confirm "Run diagnostic + backup before planning a full reinstall?" || return
  backup
  diagnose
  echo "No services were removed or reinstalled. Share this report before proceeding with a destructive rebuild."
}
fix_tcp(){ echo "TCP listener / proxy chain:"; ss -lntp; echo; journalctl --since '30 minutes ago' --no-pager | grep -Ei 'openvpn|payload|proxy|websocket|reset|EOF' | tail -100 || true; }
fix_udp(){ echo "UDP listeners:"; ss -lnup; echo; echo "Check AWS Security Group and host firewall for the exact configured UDP port."; }
fix_pam(){ echo "PAM config references:"; grep -RniE 'pam_(unix|lastlog|mkhomedir|nologin)' /etc/pam.d 2>/dev/null || true; echo; echo "No PAM files changed. A missing pam_lastlog.so warning does not necessarily mean authentication failed."; }
fix_proxy(){ echo "Proxy candidates:"; systemctl list-units --type=service --all | grep -Ei 'ws|websocket|proxy|payload|python|danted' || true; echo; pgrep -af 'python|websocket|ws-tunnel|payload' || true; }
show_menu(){
 clear 2>/dev/null || true
 cat <<'TXT'
========================================
       INSITE VPN SERVER MANAGER
========================================
 1. Install / preflight checks
 2. Repair OpenVPN
 3. Repair All Services (safe)
 4. Reinstall OpenVPN package
 5. Reinstall All (diagnose + backup only)
 6. Diagnose TCP Connection Reset
 7. Diagnose UDP
 8. Check PAM Authentication
 9. Check Payload / WebSocket Proxy
10. Full Server Status
11. Create Backup
12. Show latest Backup
 0. Exit
========================================
TXT
}
need_root
install -d -m 700 "$BACKUP_ROOT"
while true; do
 show_menu
 read -r -p "Select menu: " choice
 case "$choice" in
  1) diagnose ;;
  2) repair_openvpn ;;
  3) repair_all ;;
  4) reinstall_openvpn ;;
  5) reinstall_all ;;
  6) fix_tcp ;;
  7) fix_udp ;;
  8) fix_pam ;;
  9) fix_proxy ;;
  10) diagnose ;;
  11) backup ;;
  12) if [[ -s "$BACKUP_ROOT/LATEST" ]]; then cat "$BACKUP_ROOT/LATEST"; else echo "No backup yet."; fi ;;
  0) exit 0 ;;
  *) echo "Invalid selection." ;;
 esac
 pause
done
