#!/usr/bin/env bash
# insiteVpn one-file bootstrap; values come from configsetup.config
# Canonical insiteVpn bootstrap. All public install entrypoints route here.
set -Eeuo pipefail

REPO_OWNER="${REPO_OWNER:-Err0r32K}"
REPO_NAME="${REPO_NAME:-vps-autoscript}"
BRANCH="main"
DOMAIN=""
EMAIL="${EMAIL:-}"
WORK="$(mktemp -d -t insitevpn-setup.XXXXXX)"
cleanup() {
  rm -rf -- "$WORK"
}
trap cleanup EXIT INT TERM

say() { printf '\n[insiteVpn setup] %s\n' "$*"; }
fail() { printf '\n[insiteVpn setup] ERROR: %s\n' "$*" >&2; exit 1; }

[[ "${EUID}" -eq 0 ]] || fail "กรุณารันด้วย root: sudo bash หรือ sudo -i"

for cmd in curl tar sha256sum bash systemctl; do
  command -v "$cmd" >/dev/null 2>&1 || fail "ไม่พบคำสั่งที่จำเป็น: $cmd"
done
say "ตรวจสอบเครื่องมือพื้นฐาน: ผ่าน"

# Download the shared config first; it defines the private bootstrap domain
# and the repository identity used by every subsequent installer component.
CONFIG_URL="https://raw.githubusercontent.com/$REPO_OWNER/$REPO_NAME/$BRANCH/configsetup.config"
CONFIG_FILE="$WORK/configsetup.config"
curl --fail --location --silent --show-error --retry 3 --retry-all-errors "$CONFIG_URL" -o "$CONFIG_FILE" || fail "ดาวน์โหลด configsetup.config ไม่สำเร็จ"
# shellcheck disable=SC1090
source "$CONFIG_FILE"
for key in Vpndomian vpnname powerby usergit reponame sriptkeyname; do
  [[ -n "${!key:-}" ]] || fail "configsetup.config ไม่มีค่า $key"
done
[[ "$usergit" =~ ^[A-Za-z0-9-]+$ && "$reponame" =~ ^[A-Za-z0-9_.-]+$ ]] || fail "usergit/reponame ไม่ถูกต้อง"
# Default to the primary insite domain; an optional first argument overrides it.
DOMAIN="insite.armx1337.site"
DOMAIN_SET=0
if [[ "${1:-}" == "install" ]]; then shift; fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain)
      [[ $# -ge 2 ]] || fail "ต้องระบุโดเมนหลัง --domain"
      DOMAIN="$2"; DOMAIN_SET=1; shift 2 ;;
    --email)
      [[ $# -ge 2 ]] || fail "ต้องระบุอีเมลหลัง --email"
      EMAIL="$2"; shift 2 ;;
    --help|-h)
      echo "Usage: bash insiteinstall.sh [DOMAIN] | install [--domain DOMAIN] [--email EMAIL]"
      exit 0 ;;
    -*)
      fail "อาร์กิวเมนต์ไม่รู้จัก: $1" ;;
    *)
      [[ "$DOMAIN_SET" -eq 0 ]] || fail "ระบุโดเมนซ้ำ"
      DOMAIN="$1"; DOMAIN_SET=1; shift ;;
  esac
done
if [[ ! "$DOMAIN" =~ ^([A-Za-z0-9-]+\.)+[A-Za-z]{2,}$ ]]; then
  fail "รูปแบบโดเมนไม่ถูกต้อง: $DOMAIN"
fi
# Ensure dig is available, then resolve the requested domain and compare it
# with this VPS public IPv4 before starting the full installer.
if ! command -v dig >/dev/null 2>&1; then
  say "ไม่พบ dig — กำลังติดตั้ง dnsutils"
  command -v apt-get >/dev/null 2>&1 || fail "ไม่พบ apt-get สำหรับติดตั้ง dig"
  DEBIAN_FRONTEND=noninteractive apt-get install -y dnsutils
fi
command -v dig >/dev/null 2>&1 || fail "ติดตั้ง dig ไม่สำเร็จ"

# ตรวจหา Public IPv4: ใช้ AWS IMDSv2 ก่อน แล้วค่อย fallback ไป ipify
# ห้าม fallback เป็น IP private จาก interface เพราะ VPS หลัง NAT จะตรวจ DNS ผิด
SERVER_IPV4=""
IMDS_TOKEN="$(curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 \
  -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' \
  http://169.254.169.254/latest/api/token 2>/dev/null || true)"
if [[ -n "$IMDS_TOKEN" ]]; then
  SERVER_IPV4="$(curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 \
    -H "X-aws-ec2-metadata-token: $IMDS_TOKEN" \
    http://169.254.169.254/latest/meta-data/public-ipv4 2>/dev/null || true)"
fi
if [[ ! "$SERVER_IPV4" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
  SERVER_IPV4="$(curl -4 -fsS --max-time 10 https://api.ipify.org 2>/dev/null || true)"
fi
valid_ipv4() {
  local ip="$1" octet
  [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  IFS=. read -r -a octets <<< "$ip"
  for octet in "${octets[@]}"; do
    [[ "$octet" =~ ^[0-9]+$ ]] && ((10#$octet <= 255)) || return 1
  done
}
valid_ipv4 "$SERVER_IPV4" || fail "ตรวจหา Public IPv4 ของ VPS ไม่สำเร็จ (AWS metadata และ ipify ใช้งานไม่ได้)"
say "Server Public IPv4: $SERVER_IPV4"

mapfile -t DOMAIN_IPS < <(dig +short A "$DOMAIN" | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | sort -u)
if [[ "${#DOMAIN_IPS[@]}" -eq 0 ]]; then
  fail "dig +short $DOMAIN ไม่พบ IPv4 — ตรวจสอบ DNS A record ก่อนติดตั้ง"
fi
printf '[insiteVpn setup] DNS IPv4: %s\n' "${DOMAIN_IPS[*]}"
if ! printf '%s\n' "${DOMAIN_IPS[@]}" | grep -Fxq "$SERVER_IPV4"; then
  fail "โดเมน $DOMAIN ชี้ไปที่ ${DOMAIN_IPS[*]} ไม่ตรงกับ Server IPv4 $SERVER_IPV4 — แก้ DNS A record ให้ชี้มาที่ VPS ก่อน"
fi
say "ตรวจสอบ DNS ผ่าน: $DOMAIN -> $SERVER_IPV4"

REPO_OWNER="$usergit"
REPO_NAME="$reponame"
say "Config: $vpnname · Powered by $powerby"
say "ตรวจสอบโดเมนที่กำหนดไว้: $DOMAIN"
say "ดาวน์โหลดไฟล์ติดตั้งและส่วนประกอบจาก GitHub..."
ARCHIVE="$WORK/source.tar.gz"
curl --fail --location --silent --show-error --retry 3 --retry-all-errors --connect-timeout 15 \
  "https://codeload.github.com/$REPO_OWNER/$REPO_NAME/tar.gz/refs/heads/$BRANCH" \
  -o "$ARCHIVE"
tar -xzf "$ARCHIVE" -C "$WORK"
SOURCE_DIR="$WORK/$REPO_NAME-$BRANCH"
[[ -s "$SOURCE_DIR/setup-full.sh" ]] || fail "ไม่พบ setup-full.sh ในแพ็กเกจ GitHub"
[[ -s "$SOURCE_DIR/install.sh" ]] || fail "ไม่พบ install.sh ในแพ็กเกจ GitHub"
[[ -s "$SOURCE_DIR/insite-openvpn-manager/install.sh" ]] || fail "ไม่พบตัวติดตั้ง insiteVpn Manager"
[[ -s "$SOURCE_DIR/insite-openvpn-manager/manager.sh" ]] || fail "ไม่พบ manager.sh"
bash -n "$SOURCE_DIR/setup-full.sh" || fail "setup-full.sh มี syntax error"
bash -n "$SOURCE_DIR/install.sh" || fail "install.sh มี syntax error"
bash -n "$SOURCE_DIR/insite-openvpn-manager/install.sh" || fail "manager installer มี syntax error"
bash -n "$SOURCE_DIR/insite-openvpn-manager/manager.sh" || fail "manager.sh มี syntax error"
say "ตรวจสอบไฟล์ติดตั้งและ syntax ทุกไฟล์: ผ่าน"

say "เริ่มติดตั้ง insiteVpn สำหรับ $DOMAIN"
args=(install --domain "$DOMAIN")
if [[ -n "$EMAIL" ]]; then args+=(--email "$EMAIL"); fi
INSITE_INSTALL_INTERNAL=1 VPS_AUTOSCRIPT_CONFIG="$CONFIG_FILE" bash "$SOURCE_DIR/setup-full.sh" "${args[@]}"

say "ตรวจสอบผลหลังติดตั้ง"
command -v menu >/dev/null 2>&1 || fail "ไม่พบคำสั่ง menu"
[[ -x /usr/local/bin/insite-vpn ]] || fail "ไม่พบคำสั่ง insite-vpn"
[[ -s /usr/local/lib/insite-openvpn-manager/manager.sh ]] || fail "manager.sh ไม่ถูกติดตั้ง"
bash -n /usr/local/lib/insite-openvpn-manager/manager.sh || fail "manager.sh ที่ติดตั้งมี syntax error"
MANAGE="/usr/local/lib/vps-autoscript/manage.py"
[[ -s "$MANAGE" ]] || fail "ไม่พบ manage.py หลังติดตั้ง"
python3 - "$MANAGE" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
try:
    compile(p.read_bytes(), str(p), "exec")
except Exception as exc:
    raise SystemExit(f"manage.py syntax verification failed: {exc}")
print("manage.py syntax verification: OK")
PY
say "ตรวจสอบ SSH TCP/22 โดยไม่รีสตาร์ท SSH"
sshd -t || fail "sshd config ไม่ผ่าน — ไม่แก้ไขหรือรีสตาร์ท SSH เพื่อป้องกันการหลุด"
command -v ss >/dev/null 2>&1 || fail "ไม่พบคำสั่ง ss สำหรับตรวจสอบพอร์ต SSH"
ss -H -ltn 'sport = :22' | grep -q . || fail "ไม่พบ SSH listener ที่พอร์ต 22 — หยุดโดยไม่รีสตาร์ท SSH หรือรีบูท VPS"
printf '\n========================================\n'
printf '       insiteVpn INSTALL SUCCESSFUL\n'
printf '          Power By ArmX1337\n'
printf '========================================\n'
printf 'Completed: core installer 19/19 stages + manager + final checks\n'
printf 'Verified: menu, manager, SSH configuration and TCP port 22 listener\n'
printf 'SSH service/socket were not restarted.\n'
printf 'VPS was NOT rebooted. Installation is complete.\n'
printf 'You may reboot manually later if required.\n\n'
