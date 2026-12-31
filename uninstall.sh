#!/usr/bin/env bash
# insiteVpn FULL CLEAN uninstaller
# Removes project-managed services when the manager is available, then removes
# the known project source folders and backup artifacts. OpenSSH/TCP 22 are kept.
set -Eeuo pipefail

LOG="/root/vps-autoscript-uninstall.log"
MANAGE_INSTALLED="/usr/local/lib/vps-autoscript/manage.py"
PROJECT_ROOT="/root/vps-autoscript"
MANAGE_LOCAL="$PROJECT_ROOT/manage.py"
WORK="$(mktemp -d -t insitevpn-uninstall.XXXXXX)"
trap 'rm -rf -- "$WORK"' EXIT

if [[ "${EUID}" -ne 0 ]]; then
  echo "กรุณารันด้วย root: sudo bash uninstall.sh" >&2
  exit 1
fi

MANAGE=""
if [[ -s "$MANAGE_INSTALLED" ]]; then
  MANAGE="$MANAGE_INSTALLED"
elif [[ -s "$MANAGE_LOCAL" ]]; then
  MANAGE="$MANAGE_LOCAL"
else
  # A partial/old checkout may be missing manage.py. Fetch the matching
  # FULL CLEAN manager so menu option 19 can still remove installed services.
  if command -v curl >/dev/null 2>&1; then
    if curl -fsSL --connect-timeout 10 --max-time 120 \
      "https://raw.githubusercontent.com/Err0r32k/vps-autoscript/main/manage.py" \
      -o "$WORK/manage.py" && python3 -m py_compile "$WORK/manage.py"; then
      MANAGE="$WORK/manage.py"
    fi
  fi
fi

echo "=============================================================="
echo " insiteVpn FULL CLEAN — Powered by ArmX1337"
echo "=============================================================="
if [[ -n "$MANAGE" ]]; then
  echo "พบตัวจัดการ: $MANAGE"
  echo "จะถอนบริการ/คอนฟิก/แพ็กเกจที่ตัวจัดการของโปรเจกต์ดูแล"
else
  echo "ไม่พบ manage.py ทั้งในตำแหน่งติดตั้งและโฟลเดอร์ repo"
  echo "โหมดนี้จะลบเฉพาะ source code และไฟล์ backup ที่ระบุไว้"
  echo "บริการ VPN หรือแพ็กเกจที่ติดตั้งไว้เดิมอาจยังคงอยู่"
fi
echo
echo "โฟลเดอร์/ไฟล์ที่จะลบ:"
echo " - /root/vps-autoscript"
echo " - /root/insite-openvpn-manager"
echo " - /root/install.sh และ /root/install.sh.backup"
echo " - /root/uninstall.sh, /root/setup.sh และไฟล์ backup ของโปรเจกต์"
echo " - /root/vps-autoscript-backup-*.json"
echo " - ไฟล์ Python, setup scripts และ web_panel.py.back.* ภายใน repo"
echo
echo "จะเก็บ SSH server, SSH host keys และพอร์ต TCP/22 ไว้"
echo "คำเตือน: การถอนระบบอาจตัดการเชื่อมต่อ VPN และลบข้อมูลถาวร"
echo
read -r -p 'พิมพ์ DELETE เพื่อยืนยันการลบทั้งหมด: ' answer
if [[ "$answer" != "DELETE" ]]; then
  echo "ยกเลิกแล้ว — ไม่มีการเปลี่ยนแปลง"
  exit 0
fi

echo
if [[ -n "$MANAGE" ]]; then
  echo "เริ่มถอนบริการและคอนฟิกที่โปรเจกต์จัดการ..."
  python3 "$MANAGE" uninstall --yes 2>&1 | tee -a "$LOG"
else
  echo "ข้ามการถอนบริการ: ไม่พบ manage.py" | tee -a "$LOG"
fi

# Delete only explicitly known project directories and root-level artifacts.
for dir in "$PROJECT_ROOT" "/root/insite-openvpn-manager"; do
  if [[ -d "$dir" ]]; then
    echo "ลบโฟลเดอร์โปรเจกต์: $dir"
    rm -rf -- "$dir"
  fi
done

for file in /root/install.sh /root/install.sh.backup /root/setup.sh /root/setup.sh.back; do
  if [[ -f "$file" || -L "$file" ]]; then
    echo "ลบไฟล์: $file"
    rm -f -- "$file"
  fi
done

# Remove timestamped JSON backups created by this project only.
find /root -maxdepth 1 -type f -name 'vps-autoscript-backup-*.json' -print -delete

# Installed project library can remain if the manager was unavailable.
if [[ -d /usr/local/lib/vps-autoscript ]]; then
  echo "ลบไลบรารีโปรเจกต์: /usr/local/lib/vps-autoscript"
  rm -rf -- /usr/local/lib/vps-autoscript
fi

echo
if command -v sshd >/dev/null 2>&1 && sshd -t; then
  echo "ตรวจสอบ sshd config: OK"
else
  echo "คำเตือน: sshd -t ไม่ผ่าน กรุณาอย่าปิด SSH session ปัจจุบัน"
  exit 1
fi

if systemctl is-active --quiet ssh || systemctl is-active --quiet ssh.socket; then
  echo "OpenSSH ยังทำงานอยู่ — เก็บ SSH port 22 ไว้"
else
  echo "คำเตือน: ไม่พบ ssh/ssh.socket ที่ active — อย่าปิด session ปัจจุบัน"
  exit 1
fi

systemctl daemon-reload
if systemctl restart ssh; then
  echo "OpenSSH restarted successfully."
else
  echo "คำเตือน: รีสตาร์ท OpenSSH ไม่สำเร็จ — อย่าปิด SSH session ปัจจุบัน"
fi

# Remove this downloaded uninstaller and its old log after all work is complete.
rm -f -- /root/uninstall.sh "$LOG"

echo
echo "ลบ source code และไฟล์ backup ที่ระบุแล้ว"
if [[ -z "$MANAGE" ]]; then
  echo "หมายเหตุ: เนื่องจากไม่พบ manage.py บริการ/แพ็กเกจ VPN เดิมอาจยังเหลืออยู่"
fi
echo "กด Enter เพื่อรีบูท VPS ทันที (กด Ctrl+C เพื่อยกเลิก)"
read -r _ </dev/tty
echo "กำลังรีบูท VPS..."
systemctl reboot
