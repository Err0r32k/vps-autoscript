#!/usr/bin/env bash
# insiteVpn one-file bootstrap for insite.armx1337.site
# Usage: curl -fsSL https://raw.githubusercontent.com/Err0r32k/vps-autoscript/main/insitesetup.sh | sudo bash
set -Eeuo pipefail

REPO="https://github.com/Err0r32k/vps-autoscript.git"
BRANCH="main"
DOMAIN="insite.armx1337.site"
EMAIL="${EMAIL:-}"
WORK="$(mktemp -d -t insitevpn-setup.XXXXXX)"
cleanup() {
  rm -rf -- "$WORK"
}
trap cleanup EXIT INT TERM

say() { printf '\n[insiteVpn setup] %s\n' "$*"; }
fail() { printf '\n[insiteVpn setup] ERROR: %s\n' "$*" >&2; exit 1; }

[[ "${EUID}" -eq 0 ]] || fail "กรุณารันด้วย root: sudo bash หรือ sudo -i"

for cmd in curl tar; do
  command -v "$cmd" >/dev/null 2>&1 || fail "ไม่พบ $cmd กรุณาติดตั้งก่อน"
done

say "ตรวจสอบโดเมนที่กำหนดไว้: $DOMAIN"
say "ดาวน์โหลดไฟล์ติดตั้งและส่วนประกอบจาก GitHub..."
ARCHIVE="$WORK/source.tar.gz"
curl --fail --location --silent --show-error \
  "https://codeload.github.com/Err0r32k/vps-autoscript/tar.gz/refs/heads/$BRANCH" \
  -o "$ARCHIVE"
tar -xzf "$ARCHIVE" -C "$WORK"
SOURCE_DIR="$WORK/vps-autoscript-$BRANCH"
[[ -s "$SOURCE_DIR/setup-full.sh" ]] || fail "ไม่พบ setup-full.sh ในแพ็กเกจ GitHub"
[[ -s "$SOURCE_DIR/install.sh" ]] || fail "ไม่พบ install.sh ในแพ็กเกจ GitHub"
[[ -s "$SOURCE_DIR/insite-openvpn-manager/install.sh" ]] || fail "ไม่พบตัวติดตั้ง insiteVpn Manager"

say "เริ่มติดตั้ง insiteVpn สำหรับ $DOMAIN"
args=(install --domain "$DOMAIN")
if [[ -n "$EMAIL" ]]; then args+=(--email "$EMAIL"); fi
bash "$SOURCE_DIR/setup-full.sh" "${args[@]}"

say "ติดตั้งเสร็จ — ตรวจสอบคำสั่งเมนู"
command -v menu >/dev/null 2>&1 || fail "ติดตั้งจบแต่ไม่พบคำสั่ง menu กรุณาตรวจ log"
say "สำเร็จ! เปิดเมนูด้วยคำสั่ง: menu"
say "โหลด systemd ใหม่และรีสตาร์ท OpenSSH..."
systemctl daemon-reload
if systemctl restart ssh; then
  say "OpenSSH restarted successfully (port 22 configuration preserved)."
else
  say "WARNING: รีสตาร์ท OpenSSH ไม่สำเร็จ — อย่าปิด SSH session ปัจจุบัน"
fi
say "ติดตั้งเสร็จแล้ว ต้องการรีบูท VPS เพื่อเริ่มบริการทั้งหมดใหม่หรือไม่?"
read -r -p "Reboot now? [y/N]: " reboot_answer
case "$reboot_answer" in
  y|Y|yes|YES)
    say "กำลังรีบูท VPS..."
    systemctl reboot
    ;;
  *)
    say "ข้ามการรีบูท — สามารถรีบูทภายหลังด้วย: sudo reboot"
    ;;
esac
say "ไฟล์ชั่วคราวระหว่างติดตั้งจะถูกลบอัตโนมัติเมื่อสคริปต์จบ"
