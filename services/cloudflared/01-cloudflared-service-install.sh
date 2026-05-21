#!/usr/bin/env bash
set -Eeuo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT_DIR/utils/logging.sh"; start_log "cloudflared-service-install"
source "$ROOT_DIR/utils/env-loader.sh"; load_all_env
source "$ROOT_DIR/utils/remote.sh"

VM=103
DOMAIN="${DOMAIN:-bacmastercloud.com}"
TUNNEL_NAME="${CLOUDFLARE_TUNNEL_NAME:-homelab-v235}"
WORK="/tmp/hv236-cloudflared"
rm -rf "$WORK"; mkdir -p "$WORK"

cp "$ROOT_DIR/services/cloudflared/routes.env" "$WORK/routes.env"
cp "$ROOT_DIR/services/cloudflared/api-routes.env" "$WORK/api-routes.env"

cat > "$WORK/install-cloudflared-native.sh" <<'REMOTE'
#!/usr/bin/env bash
set -Eeuo pipefail
set +H

DOMAIN="${DOMAIN:-bacmastercloud.com}"
TUNNEL_NAME="${TUNNEL_NAME:-homelab-v235}"
ROUTES_FILE="/tmp/hv236-cloudflared/routes.env"
API_ROUTES_FILE="/tmp/hv236-cloudflared/api-routes.env"

export DEBIAN_FRONTEND=noninteractive

echo
echo "🌩️ Homelab v2.3.7 - Cloudflared interactive login + routes"
echo "Tunnel : $TUNNEL_NAME"
echo "Domain : $DOMAIN"
echo

echo "📦 Paketler kontrol ediliyor..."
apt update >/dev/null
apt install -y curl jq python3 ca-certificates >/dev/null

if ! command -v cloudflared >/dev/null 2>&1; then
  echo "📥 cloudflared kuruluyor..."
  curl -fsSL -o /tmp/cloudflared.deb \
    https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64.deb
  dpkg -i /tmp/cloudflared.deb
fi

mkdir -p /root/.cloudflared /etc/cloudflared

CF_CERT="${HOME}/.cloudflared/cert.pem"
ROOT_CERT="/root/.cloudflared/cert.pem"

if [[ ! -f "$ROOT_CERT" && ! -f "$CF_CERT" ]]; then
  cat <<LOGIN

🔑 Cloudflare login gerekiyor.
Açılan URL'yi Windows tarayıcıda açıp bacmastercloud.com domainini authorize et.
Token istenmez; browser login + cert.pem yöntemi kullanılır.

LOGIN
  cloudflared tunnel login
fi

if [[ -f "$CF_CERT" && ! -f "$ROOT_CERT" ]]; then
  cp "$CF_CERT" "$ROOT_CERT"
fi

if [[ ! -f "$ROOT_CERT" ]]; then
  echo "❌ Cloudflare cert.pem bulunamadı: $ROOT_CERT"
  echo "Tekrar dene: cloudflared tunnel login"
  exit 1
fi

echo
echo "🕳️ Tunnel kontrol/oluşturma..."
TUNNEL_ID="$(cloudflared tunnel list --output json 2>/dev/null | jq -r --arg name "$TUNNEL_NAME" '.[] | select(.name==$name) | .id' | head -n1 || true)"

if [[ -z "$TUNNEL_ID" || "$TUNNEL_ID" == "null" ]]; then
  echo "Tunnel yok, oluşturuluyor: $TUNNEL_NAME"
  cloudflared tunnel create "$TUNNEL_NAME"
  TUNNEL_ID="$(cloudflared tunnel list --output json | jq -r --arg name "$TUNNEL_NAME" '.[] | select(.name==$name) | .id' | head -n1)"
else
  echo "✅ Tunnel bulundu: $TUNNEL_NAME / $TUNNEL_ID"
fi

if [[ -z "$TUNNEL_ID" || "$TUNNEL_ID" == "null" ]]; then
  echo "❌ Tunnel ID bulunamadı."
  exit 1
fi

CRED_SRC="/root/.cloudflared/${TUNNEL_ID}.json"
CRED_DST="/etc/cloudflared/${TUNNEL_ID}.json"
if [[ -f "$CRED_SRC" ]]; then
  cp "$CRED_SRC" "$CRED_DST"
fi

if [[ ! -f "$CRED_DST" ]]; then
  echo "❌ Credentials dosyası bulunamadı: $CRED_DST"
  ls -la /root/.cloudflared /etc/cloudflared || true
  exit 1
fi

CONFIG="/etc/cloudflared/config.yml"
[[ -f "$CONFIG" ]] && cp "$CONFIG" "${CONFIG}.bak.$(date +%Y%m%d-%H%M%S)" || true

write_ingress_entry() {
  local name="$1" service="$2" host="$3"
  [[ -z "$host" || "$host" =~ ^# ]] && return 0
  cat >> "$CONFIG" <<YAML
  - hostname: ${host}
    service: ${service}
YAML
  if [[ "$service" == https://192.168.50.100:8006* ]]; then
    cat >> "$CONFIG" <<'YAML'
    originRequest:
      noTLSVerify: true
YAML
  fi
}

echo
echo "📝 config.yml yazılıyor: $CONFIG"
cat > "$CONFIG" <<YAML
tunnel: ${TUNNEL_ID}
credentials-file: /etc/cloudflared/${TUNNEL_ID}.json

protocol: quic
loglevel: info

ingress:
YAML

while IFS='|' read -r name service host; do
  [[ -z "${name:-}" || "$name" =~ ^# ]] && continue
  write_ingress_entry "$name" "$service" "$host"
done < "$ROUTES_FILE"

while IFS='|' read -r name service host; do
  [[ -z "${name:-}" || "$name" =~ ^# ]] && continue
  write_ingress_entry "$name" "$service" "$host"
done < "$API_ROUTES_FILE"

cat >> "$CONFIG" <<'YAML'
  - service: http_status:404
YAML

echo
echo "🔎 Ingress validate..."
cloudflared tunnel ingress validate --config "$CONFIG"

echo
echo "🌐 DNS route kayıtları oluşturuluyor/güncelleniyor..."
route_dns() {
  local host="$1"
  [[ -z "$host" || "$host" =~ ^# ]] && return 0
  echo "➡️ $host"
  cloudflared tunnel route dns "$TUNNEL_NAME" "$host" || true
}

while IFS='|' read -r name service host; do
  [[ -z "${name:-}" || "$name" =~ ^# ]] && continue
  route_dns "$host"
done < "$ROUTES_FILE"

while IFS='|' read -r name service host; do
  [[ -z "${name:-}" || "$name" =~ ^# ]] && continue
  route_dns "$host"
done < "$API_ROUTES_FILE"

echo
echo "🔧 cloudflared servisi kuruluyor/güncelleniyor..."
if systemctl list-unit-files | grep -q '^cloudflared.service'; then
  systemctl restart cloudflared
else
  cloudflared service install || true
  systemctl enable --now cloudflared || true
fi

sleep 4

echo
echo "📋 cloudflared status:"
systemctl --no-pager --full status cloudflared | sed -n '1,18p' || true

echo
echo "✅ Cloudflared tamamlandı."
echo "Config: $CONFIG"
echo "Tunnel: $TUNNEL_NAME / $TUNNEL_ID"
REMOTE

chmod +x "$WORK/install-cloudflared-native.sh"
rscp "$WORK" "$VM" "/tmp/"
rssh "$VM" "sudo DOMAIN='$DOMAIN' TUNNEL_NAME='$TUNNEL_NAME' bash /tmp/hv236-cloudflared/install-cloudflared-native.sh"
