#!/usr/bin/env bash
set -Eeuo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT_DIR/utils/logging.sh"; start_log "nextcloud-local-cloudflare-fix"
source "$ROOT_DIR/utils/remote.sh"
TMP="$(mktemp -d)"
cat > "$TMP/nextcloud-local-fix.sh" <<'REMOTE'
#!/usr/bin/env bash
set -Eeuo pipefail
occ(){ docker exec -u www-data hb-nextcloud php occ "$@"; }
for _ in $(seq 1 80); do docker exec hb-nextcloud php -v >/dev/null 2>&1 && break; sleep 3; done
occ config:system:set trusted_domains 0 --value='192.168.50.104' || true
occ config:system:set trusted_domains 1 --value='cloud.bacmastercloud.com' || true
occ config:system:set trusted_domains 2 --value='cloud-api.bacmastercloud.com' || true
occ config:system:delete overwritehost || true
occ config:system:delete overwriteprotocol || true
occ config:system:set overwrite.cli.url --value='http://192.168.50.104:8080' || true
occ maintenance:repair || true
REMOTE
chmod +x "$TMP/nextcloud-local-fix.sh"
rscp "$TMP/nextcloud-local-fix.sh" 104 /tmp/hv23-nextcloud-local-fix.sh
rssh 104 "sudo bash /tmp/hv23-nextcloud-local-fix.sh"
rm -rf "$TMP"
