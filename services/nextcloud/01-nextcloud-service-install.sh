#!/usr/bin/env bash
set -Eeuo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$ROOT_DIR/utils/logging.sh"; start_log "nextcloud-service-install"
source "$ROOT_DIR/utils/env-loader.sh"; load_all_env
source "$ROOT_DIR/utils/remote.sh"
VM=104; WORK=/tmp/hv237-nextcloud; rm -rf "$WORK"; mkdir -p "$WORK"
source "$ROOT_DIR/utils/env-write.sh"
{
  write_env_header
  write_env_line TZ "${TZ:-Europe/Istanbul}"
  write_env_line MYSQL_PASSWORD "${NEXTCLOUD_DB_PASS:-${MEDIA_PASS:-}}"
  write_env_line MYSQL_DATABASE "nextcloud"
  write_env_line MYSQL_USER "nextcloud"
  write_env_line MYSQL_ROOT_PASSWORD "${NEXTCLOUD_DB_PASS:-${MEDIA_PASS:-}}"
  write_env_line NEXTCLOUD_ADMIN_USER "${NEXTCLOUD_ADMIN_USER:-bacmaster}"
  write_env_line NEXTCLOUD_ADMIN_PASSWORD "${NEXTCLOUD_ADMIN_PASS:-${BACMASTER_PASS:-}}"
  write_env_line NEXTCLOUD_TRUSTED_DOMAINS "192.168.50.104 cloud.bacmastercloud.com cloud-api.bacmastercloud.com"
  write_env_line OVERWRITECLIURL "http://192.168.50.104:8080"
} > "$WORK/.env"
cat > "$WORK/docker-compose.yml" <<'EOF'
networks:
  homelab:
    external: true
services:
  db:
    image: mariadb:11
    container_name: hb-nextcloud-db
    restart: unless-stopped
    networks: [homelab]
    command: --transaction-isolation=READ-COMMITTED --binlog-format=ROW
    environment:
      - MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD}
      - MYSQL_PASSWORD=${MYSQL_PASSWORD}
      - MYSQL_DATABASE=${MYSQL_DATABASE}
      - MYSQL_USER=${MYSQL_USER}
    volumes:
      - ./db:/var/lib/mysql
  redis:
    image: redis:7-alpine
    container_name: hb-nextcloud-redis
    restart: unless-stopped
    networks: [homelab]
  app:
    image: nextcloud:stable-apache
    container_name: hb-nextcloud
    restart: unless-stopped
    networks: [homelab]
    depends_on:
      - db
      - redis
    ports:
      - "8080:80"
    environment:
      - MYSQL_HOST=db
      - MYSQL_PASSWORD=${MYSQL_PASSWORD}
      - MYSQL_DATABASE=${MYSQL_DATABASE}
      - MYSQL_USER=${MYSQL_USER}
      - NEXTCLOUD_ADMIN_USER=${NEXTCLOUD_ADMIN_USER}
      - NEXTCLOUD_ADMIN_PASSWORD=${NEXTCLOUD_ADMIN_PASSWORD}
      - NEXTCLOUD_TRUSTED_DOMAINS=${NEXTCLOUD_TRUSTED_DOMAINS}
      - REDIS_HOST=redis
      - OVERWRITECLIURL=${OVERWRITECLIURL}
    volumes:
      - ./nextcloud:/var/www/html
      - /mnt/nextcloud/data:/var/www/html/data
      - /mnt/private-documents:/mnt/private-documents
EOF
cat > "$WORK/install.sh" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
apt update >/dev/null
apt install -y nfs-common >/dev/null
mkdir -p /opt/homelab/nextcloud /mnt/nextcloud /mnt/private-documents
if ! grep -qsE '^192\.168\.50\.101:/mnt/tank/nextcloud\s+/mnt/nextcloud\s+' /etc/fstab; then
  echo '192.168.50.101:/mnt/tank/nextcloud /mnt/nextcloud nfs defaults,_netdev,x-systemd.automount,nofail 0 0' >> /etc/fstab
fi
systemctl daemon-reload
mount /mnt/nextcloud 2>/dev/null || mount -a || true
if ! mountpoint -q /mnt/nextcloud; then
  echo '❌ /mnt/nextcloud mount değil. Önce TrueNAS API bootstrap ile /mnt/tank/nextcloud NFS share oluştur.'
  exit 1
fi
mkdir -p /mnt/nextcloud/data
cp /tmp/hv237-nextcloud/docker-compose.yml /opt/homelab/nextcloud/docker-compose.yml
cp /tmp/hv237-nextcloud/.env /opt/homelab/nextcloud/.env
cd /opt/homelab/nextcloud
docker network create homelab >/dev/null 2>&1 || true
docker compose pull
docker compose up -d
sleep 8
docker exec hb-nextcloud df -h /var/www/html/data || true
EOF
chmod +x "$WORK/install.sh"
rscp "$WORK" "$VM" "/tmp/"
rssh "$VM" "sudo /tmp/hv237-nextcloud/install.sh"
