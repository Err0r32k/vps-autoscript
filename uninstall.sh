#!/usr/bin/env bash
# insiteVpn FULL CLEAN uninstaller
# Removes this project's VPN stack using the installed, tested manager.
# OpenSSH and TCP/22 are intentionally preserved.
set -Eeuo pipefail

MANAGE="/usr/local/lib/vps-autoscript/manage.py"
LOG="/root/vps-autoscript-uninstall.log"

if [[ "${EUID}" -ne 0 ]]; then
  echo "กรุณารันด้วย root: sudo bash uninstall.sh" >&2
  exit 1
fi

if [[ ! -s "$MANAGE" ]]; then
  echo "ไม่พบตัวจัดการที่ติดตั้งไว้: $MANAGE" >&2
  echo "ไฟล์นี้ใช้ถอนการติดตั้งระบบ insiteVpn ที่ติดตั้งจาก repo นี้เท่านั้น" >&2
  exit 1
fi

echo "=============================================================="
echo " insiteVpn FULL CLEAN — Powered by ArmX1337"
echo "=============================================================="
echo "การถอนนี้จะลบ:"
echo " - บริการและไฟล์คอนฟิก VPN ของ vps-autoscript"
echo " - บัญชี tunnel ที่ระบบนี้สร้าง"
echo " - แพ็กเกจ VPN ที่ระบบนี้ติดตั้ง รวม nginx/haproxy/openvpn ฯลฯ"
echo " - ใบรับรอง Let's Encrypt, log และ cache ของโปรเจกต์"
echo
echo "จะเก็บไว้:"
echo " - OpenSSH server, SSH host keys และการเข้าถึง SSH TCP/22"
echo " - systemd, network stack และแพ็กเกจพื้นฐานของ Ubuntu"
echo
echo "คำเตือน: การเชื่อมต่อ VPN ทั้งหมดจะถูกตัด และข้อมูลบัญชี/คอนฟิก"
echo "ของโปรเจกต์จะถูกลบถาวร โปรดดาวน์โหลด backup ก่อนถ้าต้องการเก็บไว้"
echo
read -r -p 'พิมพ์ DELETE เพื่อยืนยันการถอนทั้งหมด: ' answer
if [[ "$answer" != "DELETE" ]]; then
  echo "ยกเลิกแล้ว — ไม่มีการเปลี่ยนแปลง"
  exit 0
fi

echo
# Remove only backup artifacts produced by this project updater.
# Scope is limited to the known checkout and installed project directory;
# never sweep unrelated user/system files.
PROJECT_ROOT="/root/vps-autoscript"
remove_project_backups() {
  local dir="$1"
  [[ -d "$dir" ]] || return 0
  echo "ลบไฟล์ backup ของโปรเจกต์ใน: $dir"
  find "$dir" -type f \\
    \\( -name '*.back' -o -name '*.back.*' \\\) -print -delete
  # Timestamped updater snapshots are also project-owned and are removed.
  if [[ -d "$dir/.update-backups" ]]; then
    rm -rf -- "$dir/.update-backups"
    echo "removed $dir/.update-backups"
  fi
}

echo "เริ่ม FULL CLEAN..."
python3 "$MANAGE" uninstall --yes 2>&1 | tee -a "$LOG"

# The manager removes /usr/local/lib/vps-autoscript. Also clean adjacent
# .back and timestamped .back.* files in the known project checkout.
remove_project_backups "$PROJECT_ROOT"

echo
if command -v sshd >/dev/null 2>&1 && sshd -t; then
  echo "ตรวจสอบ sshd config: OK"
else
  echo "คำเตือน: sshd -t ไม่ผ่าน กรุณาอย่าปิด SSH session ปัจจุบัน"
  exit 1
fi

if systemctl is-active --quiet ssh; then
  echo "OpenSSH service: active"
elif systemctl is-active --quiet ssh.socket; then
  echo "OpenSSH socket: active"
else
  echo "คำเตือน: ไม่พบ ssh/ssh.socket ที่ active — อย่าปิด session ปัจจุบัน"
  exit 1
fi

echo "FULL CLEAN เสร็จแล้ว — OpenSSH และ port 22 ถูกเก็บไว้"
echo "Uninstall log: $LOG"
echo
echo "โหลด systemd ใหม่และรีสตาร์ท OpenSSH..."
systemctl daemon-reload
if systemctl restart ssh; then
  echo "OpenSSH restarted successfully."
else
  echo "คำเตือน: รีสตาร์ท OpenSSH ไม่สำเร็จ — อย่าปิด SSH session ปัจจุบัน"
fi
echo
read -r -p "ถอนติดตั้งเสร็จแล้ว ต้องการรีบูท VPS ตอนนี้หรือไม่? [y/N]: " reboot_answer
case "$reboot_answer" in
  y|Y|yes|YES)
    echo "กำลังรีบูท VPS..."
    systemctl reboot
    ;;
  *)
    echo "ข้ามการรีบูท — สามารถรีบูทภายหลังด้วย: sudo reboot"
    ;;
esac
