#!/usr/bin/env bash
set -Eeuo pipefail

# =====================================================================
# db01-guest-customization.sh
#
# Role:
#   db01 is the PostgreSQL database VM for the lab.
#
# Network:
#   DATA-NET
#   IP:      10.10.20.10/24
#   Gateway: 10.10.20.1 = fw01 DATA interface
#
# Purpose:
#   Store persistent application state:
#     - users
#     - games
#     - honeypot_attempts
#     - audit_events
#
# Access model:
#   Kubernetes app -> db01:5432
#   ops01          -> db01:22 and db01:5432
#   WAN/Home LAN   -> denied by fw01
# =====================================================================

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

SCRIPT_VERSION="2026-05-10-db01-postgres"
PHASE="${1:-postcustomization}"
LOG_FILE="/var/log/db01-guest-customization.log"

mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'echo "[ERROR] $(date -Is) phase=${PHASE} line=${LINENO} exit_code=$?"' ERR

log() {
  echo "[db01-customization] $(date -Is) $*"
}

if [[ "${EUID}" -ne 0 ]]; then
  echo "This script must run as root."
  exit 1
fi

log "Started. version=${SCRIPT_VERSION} phase=${PHASE}"

case "${PHASE}" in
  precustomization)
    log "precustomization phase detected; exiting successfully."
    exit 0
    ;;
  postcustomization|"")
    log "postcustomization phase detected; configuring db01."
    ;;
  *)
    log "Unknown phase '${PHASE}'; continuing as postcustomization."
    ;;
esac

# ---------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------

HOSTNAME_SHORT="db01"
HOSTNAME_FQDN="db01.lab.local"
LAB_DOMAIN="lab.local"

DB_IP="10.10.20.10"
DB_CIDR="10.10.20.10/24"
DB_GATEWAY="10.10.20.1"

DNS_SERVERS="1.1.1.1,8.8.8.8"

K8S_NET="10.10.10.0/24"
K8S_POD_CIDR="10.42.0.0/16"
OPS01_IP="10.10.30.10"

DB_NAME="rbac_lab"
DB_APP_USER="rbac_app"

# Lab password only. Later you can move this into a Terraform sensitive variable
# or Kubernetes Secret.
DB_APP_PASSWORD="LabPass123"

POSTGRES_PORT="5432"

# ---------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------

all_vm_nics() {
  local iface ifindex

  for path in /sys/class/net/*; do
    iface="$(basename "$path")"
    [[ "$iface" == "lo" ]] && continue
    [[ -e "/sys/class/net/${iface}/device" ]] || continue

    ifindex="$(cat "/sys/class/net/${iface}/ifindex")"
    printf '%s %s\n' "$ifindex" "$iface"
  done | sort -n | awk '{print $2}'
}

detect_data_interface() {
  DATA_IF="$(ip -o -4 addr show | awk -v ip="${DB_IP}" '$4 ~ "^" ip "/" { print $2; exit }' || true)"

  if [[ -n "${DATA_IF:-}" ]]; then
    return 0
  fi

  DATA_IF="$(all_vm_nics | head -n1 || true)"

  if [[ -n "${DATA_IF:-}" ]]; then
    return 0
  fi

  return 1
}

apt_wait() {
  command -v fuser >/dev/null 2>&1 || return 0

  for _ in $(seq 1 60); do
    if ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 && \
       ! fuser /var/lib/dpkg/lock >/dev/null 2>&1 && \
       ! fuser /var/cache/apt/archives/lock >/dev/null 2>&1; then
      return 0
    fi

    log "Waiting for apt/dpkg locks..."
    sleep 5
  done

  return 1
}

write_netplan() {
  log "Writing /etc/netplan/99-db01.yaml for ${DATA_IF}"

  mkdir -p /etc/netplan/db01-backup

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    -exec cp -a {} /etc/netplan/db01-backup/ \; || true

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    ! -name '99-db01.yaml' \
    -exec sh -c 'mv "$1" "$1.disabled-by-db01"' _ {} \; || true

  cat > /etc/netplan/99-db01.yaml <<EOF_NETPLAN
network:
  version: 2
  renderer: networkd
  ethernets:
    ${DATA_IF}:
      dhcp4: false
      addresses:
        - ${DB_CIDR}
      routes:
        - to: default
          via: ${DB_GATEWAY}
      nameservers:
        addresses: [${DNS_SERVERS}]
        search: [${LAB_DOMAIN}]
EOF_NETPLAN

  chmod 0600 /etc/netplan/99-db01.yaml
}

apply_netplan() {
  log "Applying netplan"
  ip link set "${DATA_IF}" up || true
  netplan generate
  netplan apply || log "WARNING: netplan apply returned non-zero."

  sleep 5
  ip -br addr || true
  ip route || true
}

configure_postgres() {
  log "Configuring PostgreSQL"

  local pg_conf
  local pg_hba
  local hba_errors

  # Make sure PostgreSQL is started before querying its active config paths.
  systemctl enable --now postgresql

  # Ask PostgreSQL for the real active config paths.
  # This is better than hardcoding /etc/postgresql/14/main/...
  pg_conf="$(cd /tmp && sudo -u postgres psql -tAc "show config_file;" | xargs)"
  pg_hba="$(cd /tmp && sudo -u postgres psql -tAc "show hba_file;" | xargs)"

  if [[ -z "${pg_conf}" || -z "${pg_hba}" ]]; then
    log "ERROR: could not detect PostgreSQL config files"
    exit 1
  fi

  log "postgresql.conf: ${pg_conf}"
  log "pg_hba.conf: ${pg_hba}"

  # Listen only on the DATA-NET address.
  if grep -q '^#\?listen_addresses' "$pg_conf"; then
    sed -i "s/^#\?listen_addresses.*/listen_addresses = '${DB_IP}'/" "$pg_conf"
  else
    echo "listen_addresses = '${DB_IP}'" >> "$pg_conf"
  fi

  # Use SCRAM password hashing.
  if grep -q '^#\?password_encryption' "$pg_conf"; then
    sed -i "s/^#\?password_encryption.*/password_encryption = 'scram-sha-256'/" "$pg_conf"
  else
    echo "password_encryption = 'scram-sha-256'" >> "$pg_conf"
  fi

  # Idempotent pg_hba block for the lab.
  # This removes the previous generated block and writes a clean one.
  sed -i '/# db01 rbac lab begin/,/# db01 rbac lab end/d' "$pg_hba"

  cat >> "$pg_hba" <<EOF_HBA

# db01 rbac lab begin
# Local db01 TCP validation.
# Needed because db01-lab-check.sh connects to ${DB_IP}:5432 as ${DB_APP_USER}.
# PostgreSQL sees that as source ${DB_IP}.
host    ${DB_NAME}    ${DB_APP_USER}    ${DB_IP}/32        scram-sha-256
host    ${DB_NAME}    ${DB_APP_USER}    127.0.0.1/32       scram-sha-256

# Flask app from Kubernetes nodes.
host    ${DB_NAME}    ${DB_APP_USER}    ${K8S_NET}         scram-sha-256

# Flask app from Kubernetes pod CIDR, if source IP is preserved by CNI.
host    ${DB_NAME}    ${DB_APP_USER}    ${K8S_POD_CIDR}    scram-sha-256

# ops01 admin/psql access.
host    ${DB_NAME}    ${DB_APP_USER}    ${OPS01_IP}/32     scram-sha-256
# db01 rbac lab end
EOF_HBA

  systemctl restart postgresql

  log "Creating database and application user"

  sudo -u postgres psql -v ON_ERROR_STOP=1 <<EOF_SQL
DO \$\$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_catalog.pg_roles WHERE rolname = '${DB_APP_USER}'
  ) THEN
    CREATE ROLE ${DB_APP_USER} LOGIN PASSWORD '${DB_APP_PASSWORD}';
  ELSE
    ALTER ROLE ${DB_APP_USER} WITH LOGIN PASSWORD '${DB_APP_PASSWORD}';
  END IF;
END
\$\$;

SELECT 'CREATE DATABASE ${DB_NAME} OWNER ${DB_APP_USER}'
WHERE NOT EXISTS (
  SELECT FROM pg_database WHERE datname = '${DB_NAME}'
)\\gexec

GRANT ALL PRIVILEGES ON DATABASE ${DB_NAME} TO ${DB_APP_USER};
EOF_SQL

  sudo -u postgres psql -d "${DB_NAME}" -v ON_ERROR_STOP=1 <<EOF_SQL
GRANT ALL ON SCHEMA public TO ${DB_APP_USER};
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO ${DB_APP_USER};
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO ${DB_APP_USER};

CREATE TABLE IF NOT EXISTS lab_db_ready (
  id integer PRIMARY KEY,
  component text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO lab_db_ready (id, component, updated_at)
VALUES (1, 'db01-postgresql-ready', now())
ON CONFLICT (id)
DO UPDATE SET component = EXCLUDED.component, updated_at = now();
EOF_SQL

  systemctl restart postgresql

  log "Validating pg_hba.conf parsing"

  hba_errors="$(
    cd /tmp && sudo -u postgres psql -tAc \
      "select count(*) from pg_hba_file_rules where error is not null;" | xargs
  )"

  if [[ "${hba_errors}" != "0" ]]; then
    log "ERROR: pg_hba.conf has parse errors"
    cd /tmp && sudo -u postgres psql -c "
select line_number, type, database, user_name, address, auth_method, error
from pg_hba_file_rules
where error is not null
   or '${DB_NAME}' = any(database)
order by line_number;
"
    exit 1
  fi

  log "Validating application database login"

  PGPASSWORD="${DB_APP_PASSWORD}" psql \
    "host=${DB_IP} port=${POSTGRES_PORT} user=${DB_APP_USER} dbname=${DB_NAME} sslmode=disable" \
    -c 'select * from lab_db_ready;'

  log "PostgreSQL configuration validated successfully"
}

write_db01_config() {
  log "Writing /etc/db01-lab.conf"

  local pg_conf
  local pg_hba

  pg_conf="$(cd /tmp && sudo -u postgres psql -tAc "show config_file;" | xargs)"
  pg_hba="$(cd /tmp && sudo -u postgres psql -tAc "show hba_file;" | xargs)"

  cat > /etc/db01-lab.conf <<EOF_CONF
DB_IP="${DB_IP}"
DB_CIDR="${DB_CIDR}"
DB_GATEWAY="${DB_GATEWAY}"
DB_NAME="${DB_NAME}"
DB_APP_USER="${DB_APP_USER}"
DB_APP_PASSWORD="${DB_APP_PASSWORD}"
POSTGRES_PORT="${POSTGRES_PORT}"
K8S_NET="${K8S_NET}"
K8S_POD_CIDR="${K8S_POD_CIDR}"
OPS01_IP="${OPS01_IP}"
DATA_IF="${DATA_IF}"
PG_CONF="${pg_conf}"
PG_HBA="${pg_hba}"
EOF_CONF

  chmod 0600 /etc/db01-lab.conf
}

write_summary() {
  log "Writing /root/db01-summary.txt"

  cat > /root/db01-summary.txt <<EOF_SUMMARY
db01 summary generated at $(date -Is)

Version:
  ${SCRIPT_VERSION}

Network:
  interface: ${DATA_IF}
  ip:        ${DB_CIDR}
  gateway:   ${DB_GATEWAY}

PostgreSQL:
  listen:    ${DB_IP}:${POSTGRES_PORT}
  database:  ${DB_NAME}
  user:      ${DB_APP_USER}

Application DATABASE_URL:
  postgresql+psycopg2://${DB_APP_USER}:${DB_APP_PASSWORD}@${DB_IP}:${POSTGRES_PORT}/${DB_NAME}

Allowed database clients by pg_hba:
  ${DB_IP}/32
  127.0.0.1/32
  ${K8S_NET}
  ${K8S_POD_CIDR}
  ${OPS01_IP}/32

Useful commands:
  sudo db01-lab-check.sh
  sudo systemctl status postgresql
  sudo -u postgres psql
  PGPASSWORD='${DB_APP_PASSWORD}' psql -h ${DB_IP} -U ${DB_APP_USER} -d ${DB_NAME}
EOF_SUMMARY

  chmod 0600 /root/db01-summary.txt
}

write_check_script() {
  log "Writing /usr/local/sbin/db01-lab-check.sh"

  cat > /usr/local/sbin/db01-lab-check.sh <<'EOF_CHECK'
#!/usr/bin/env bash
set -euo pipefail

source /etc/db01-lab.conf

echo "=== db01 interfaces ==="
ip -br addr || true

echo
echo "=== routes ==="
ip route || true

echo
echo "=== services ==="
systemctl status ssh --no-pager || true
systemctl status postgresql --no-pager || true
systemctl status prometheus-node-exporter --no-pager || true

echo
echo "=== listening ports ==="
ss -lntp || true

echo
echo "=== PostgreSQL active files ==="
echo "PG_CONF=${PG_CONF}"
echo "PG_HBA=${PG_HBA}"

echo
echo "=== PostgreSQL parsed pg_hba rules ==="
cd /tmp && sudo -u postgres psql -c "
select line_number, type, database, user_name, address, auth_method, error
from pg_hba_file_rules
where error is not null
   or '${DB_NAME}' = any(database)
order by line_number;
" || true

echo
echo "=== PostgreSQL readiness ==="
pg_isready -h "${DB_IP}" -p "${POSTGRES_PORT}" || true

echo
echo "=== app database login test ==="
PGPASSWORD="${DB_APP_PASSWORD}" psql \
  "host=${DB_IP} port=${POSTGRES_PORT} user=${DB_APP_USER} dbname=${DB_NAME} sslmode=disable" \
  -c 'select * from lab_db_ready;' || true

echo
echo "=== node exporter check ==="
curl -s http://127.0.0.1:9100/metrics | head || true

echo
echo "=== gateway route check ==="
echo "Default gateway should be ${DB_GATEWAY}"
ip route | grep "default via ${DB_GATEWAY}" || true

echo
echo "=== note about ping ==="
echo "Ping to fw01 DATA gateway may be blocked by fw01 firewall input rules. This is not a db01 failure."

echo
echo "=== summary ==="
sudo cat /root/db01-summary.txt || true

echo
echo "=== recent customization log ==="
sudo tail -n 120 /var/log/db01-guest-customization.log || true
EOF_CHECK

  chmod 0755 /usr/local/sbin/db01-lab-check.sh
}

# ---------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------

log "Setting hostname"
hostnamectl set-hostname "$HOSTNAME_SHORT" || true

sed -i "/[[:space:]]${HOSTNAME_FQDN}[[:space:]]/d" /etc/hosts || true
sed -i "/[[:space:]]${HOSTNAME_SHORT}$/d" /etc/hosts || true
echo "127.0.1.1 ${HOSTNAME_FQDN} ${HOSTNAME_SHORT}" >> /etc/hosts

log "Keeping VMware DeployPkg custom scripts enabled"

mkdir -p /etc/vmware-tools

cat > /etc/vmware-tools/tools.conf <<'EOF_TOOLS'
[deployPkg]
enable-custom-scripts = true
EOF_TOOLS

systemctl enable --now ssh >/dev/null 2>&1 || true
systemctl enable --now open-vm-tools >/dev/null 2>&1 || true
systemctl restart open-vm-tools >/dev/null 2>&1 || true

log "Detecting DATA interface"
detect_data_interface || {
  log "ERROR: could not detect DATA interface"
  exit 1
}

log "Detected DATA interface: ${DATA_IF}"

write_netplan
apply_netplan

log "Installing packages"
apt_wait
apt-get update -y

apt-get install -y \
  ca-certificates \
  curl \
  dnsutils \
  iproute2 \
  net-tools \
  netplan.io \
  open-vm-tools \
  openssh-server \
  postgresql \
  postgresql-contrib \
  postgresql-client \
  tcpdump \
  traceroute

# Optional but useful later when ops01 monitors db01.
if apt-get install -y prometheus-node-exporter; then
  systemctl enable --now prometheus-node-exporter || true
else
  log "WARNING: prometheus-node-exporter install failed; continuing."
fi

configure_postgres
write_db01_config
write_summary
write_check_script

cat > /etc/motd <<'EOF_MOTD'
db01 - PostgreSQL database VM for the vSphere lab

Useful commands:
  sudo db01-lab-check.sh
  sudo systemctl status postgresql
  sudo cat /root/db01-summary.txt
  ip -br addr
  ip route
EOF_MOTD

log "Final status"
ip -br addr || true
ip route || true
systemctl is-active postgresql || true
pg_isready -h "${DB_IP}" -p "${POSTGRES_PORT}" || true

log "db01 customization finished successfully."
exit 0