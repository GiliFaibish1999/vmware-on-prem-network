#!/usr/bin/env bash
set -Eeuo pipefail

# =====================================================================
# fw01-guest-customization.sh
#
# Role:
#   fw01 is the first VM in the lab.
#   It provides routing, NAT, and firewall segmentation between:
#
#     WAN / VM Network / Home LAN
#     K8S-NET   10.10.10.0/24
#     DATA-NET  10.10.20.0/24
#     OPS-NET   10.10.30.0/24
#
# VMware customization:
#   vSphere/open-vm-tools runs this script twice:
#     - precustomization
#     - postcustomization
#
#   This script exits cleanly during precustomization and performs all
#   configuration during postcustomization.
#
# Final lab traffic model:
#
#   ops01 browsers
#     -> Kubernetes Flask honeypot app
#     -> PostgreSQL on db01
#
# Optional application paths are disabled by default and can be enabled later
# in /etc/fw01-firewalld.conf.
# =====================================================================

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

SCRIPT_VERSION="2026-05-10-clean-fw01-firewalld"
PHASE="${1:-postcustomization}"
LOG_FILE="/var/log/fw01-guest-customization.log"

mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'echo "[ERROR] $(date -Is) phase=${PHASE} line=${LINENO} exit_code=$?"' ERR

log() {
  echo "[fw01-customization] $(date -Is) $*"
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
    log "postcustomization phase detected; configuring fw01."
    ;;
  *)
    log "Unknown phase '${PHASE}'; continuing as postcustomization."
    ;;
esac

# ---------------------------------------------------------------------
# Lab constants
# ---------------------------------------------------------------------

HOSTNAME_SHORT="fw01"
HOSTNAME_FQDN="fw01.lab.local"
LAB_DOMAIN="lab.local"

# Use static here so fw01 is always reachable at the same address.
WAN_MODE="static"
WAN_STATIC_ADDRESS="192.168.1.250/24"
WAN_STATIC_GATEWAY="192.168.1.1"
WAN_DNS_SERVERS="1.1.1.1,8.8.8.8"

ADMIN_CIDR="192.168.1.0/24"
HOME_LAN_CIDR="192.168.1.0/24"

K8S_NET="10.10.10.0/24"
DATA_NET="10.10.20.0/24"
OPS_NET="10.10.30.0/24"

K8S_POD_CIDR="10.42.0.0/16"
K8S_SERVICE_CIDR="10.43.0.0/16"

FW_K8S_IP="10.10.10.1"
FW_DATA_IP="10.10.20.1"
FW_OPS_IP="10.10.30.1"

K8S_CP1_IP="10.10.10.10"
K8S_W1_IP="10.10.10.11"
K8S_W2_IP="10.10.10.12"
DB01_IP="10.10.20.10"
OPS01_IP="10.10.30.10"

SSH_PORT="22"
K8S_API_PORT="6443"
POSTGRES_PORT="5432"
NODE_EXPORTER_PORT="9100"
POSTGRES_EXPORTER_PORT="9187"

K8S_APP_NODEPORT_HTTP="30080"
K8S_APP_NODEPORT_HTTPS="30443"

PUBLIC_APP_HTTP_PORT="8080"
PUBLIC_APP_HTTPS_PORT="8443"
PUBLIC_GRAFANA_PORT="3000"
GRAFANA_TARGET_PORT="3000"

# ---------------------------------------------------------------------
# Feature toggles
# ---------------------------------------------------------------------
# Enabled from start:
#   - ops01 browsers -> Kubernetes app NodePort
#   - Kubernetes app -> db01 PostgreSQL
#   - ops01 -> Kubernetes admin/API/SSH
#   - ops01 -> db01 admin/psql/SSH
#   - ops01 -> monitoring/exporter targets
#
# Disabled from start:
#   - Home LAN/WAN -> app
#   - Home LAN/WAN -> Grafana
# ---------------------------------------------------------------------

ENABLE_K8S_TO_DB="true"
ENABLE_OPS_TO_APP="true"
ENABLE_OPS_TO_K8S_ADMIN="true"
ENABLE_OPS_TO_DB_ADMIN="true"
ENABLE_OPS_TO_MONITORING="true"
ENABLE_FW_NODE_EXPORTER="true"

ENABLE_APP_HTTP_FORWARD="false"
ENABLE_APP_HTTPS_FORWARD="false"
ENABLE_GRAFANA_FORWARD="false"

# ---------------------------------------------------------------------
# Helper functions
# ---------------------------------------------------------------------

iface_by_ipv4() {
  local ip_addr="$1"
  ip -o -4 addr show | awk -v ip="${ip_addr}" '$4 ~ "^" ip "/" { print $2; exit }'
}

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

wait_for_internal_ips() {
  local attempt

  for attempt in $(seq 1 60); do
    K8S_IF="$(iface_by_ipv4 "$FW_K8S_IP" || true)"
    DATA_IF="$(iface_by_ipv4 "$FW_DATA_IP" || true)"
    OPS_IF="$(iface_by_ipv4 "$FW_OPS_IP" || true)"

    if [[ -n "${K8S_IF}" && -n "${DATA_IF}" && -n "${OPS_IF}" ]]; then
      return 0
    fi

    log "Waiting for internal IPs. Attempt ${attempt}/60"
    ip -br addr || true
    sleep 2
  done

  log "ERROR: could not detect internal lab IPs."
  ip -br addr || true
  return 1
}

detect_wan_interface() {
  local iface

  WAN_IF="$(ip -4 route show default 0.0.0.0/0 | awk '{print $5; exit}' || true)"
  [[ -n "${WAN_IF}" ]] && return 0

  while read -r iface; do
    [[ -z "$iface" ]] && continue
    [[ "$iface" == "$K8S_IF" ]] && continue
    [[ "$iface" == "$DATA_IF" ]] && continue
    [[ "$iface" == "$OPS_IF" ]] && continue

    WAN_IF="$iface"
    return 0
  done < <(all_vm_nics)

  return 1
}

write_netplan() {
  log "Writing /etc/netplan/99-fw01-router.yaml"

  mkdir -p /etc/netplan/fw01-backup

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    -exec cp -a {} /etc/netplan/fw01-backup/ \; || true

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    ! -name '99-fw01-router.yaml' \
    -exec sh -c 'mv "$1" "$1.disabled-by-fw01"' _ {} \; || true

  cat > /etc/netplan/99-fw01-router.yaml <<EOF_NETPLAN
network:
  version: 2
  renderer: networkd
  ethernets:
    ${WAN_IF}:
EOF_NETPLAN

  if [[ "${WAN_MODE}" == "static" ]]; then
    cat >> /etc/netplan/99-fw01-router.yaml <<EOF_NETPLAN
      dhcp4: false
      addresses:
        - ${WAN_STATIC_ADDRESS}
      routes:
        - to: default
          via: ${WAN_STATIC_GATEWAY}
      nameservers:
        addresses: [${WAN_DNS_SERVERS}]
        search: [${LAB_DOMAIN}]
EOF_NETPLAN
  else
    cat >> /etc/netplan/99-fw01-router.yaml <<EOF_NETPLAN
      dhcp4: true
      dhcp4-overrides:
        use-routes: true
        use-dns: true
      nameservers:
        search: [${LAB_DOMAIN}]
EOF_NETPLAN
  fi

  cat >> /etc/netplan/99-fw01-router.yaml <<EOF_NETPLAN
    ${K8S_IF}:
      dhcp4: false
      addresses:
        - ${FW_K8S_IP}/24

    ${DATA_IF}:
      dhcp4: false
      addresses:
        - ${FW_DATA_IP}/24

    ${OPS_IF}:
      dhcp4: false
      addresses:
        - ${FW_OPS_IP}/24
EOF_NETPLAN

  chmod 0600 /etc/netplan/99-fw01-router.yaml
}

apply_netplan() {
  log "Applying netplan"
  ip link set "${WAN_IF}" up || true
  netplan generate
  netplan apply || log "WARNING: netplan apply returned non-zero."

  sleep 5
  ip -br addr || true
  ip route || true
}

# ---------------------------------------------------------------------
# Base VM preparation
# ---------------------------------------------------------------------

log "Setting hostname"
hostnamectl set-hostname "$HOSTNAME_SHORT" || true

sed -i "/[[:space:]]${HOSTNAME_FQDN}[[:space:]]/d" /etc/hosts || true
sed -i "/[[:space:]]${HOSTNAME_SHORT}$/d" /etc/hosts || true
echo "127.0.1.1 ${HOSTNAME_FQDN} ${HOSTNAME_SHORT}" >> /etc/hosts

log "Ensuring VMware custom scripts remain enabled"
mkdir -p /etc/vmware-tools

cat > /etc/vmware-tools/tools.conf <<'EOF_TOOLS'
[deployPkg]
enable-custom-scripts = true
EOF_TOOLS

systemctl enable --now ssh >/dev/null 2>&1 || true
systemctl enable --now open-vm-tools >/dev/null 2>&1 || true
systemctl restart open-vm-tools >/dev/null 2>&1 || true

# ---------------------------------------------------------------------
# Network setup
# ---------------------------------------------------------------------

log "Detecting network interfaces"

wait_for_internal_ips

detect_wan_interface || {
  log "ERROR: could not detect WAN interface."
  exit 1
}

log "Detected: WAN=${WAN_IF}, K8S=${K8S_IF}, DATA=${DATA_IF}, OPS=${OPS_IF}"

write_netplan
apply_netplan

log "Configuring kernel routing"

cat > /etc/sysctl.d/99-fw01-routing.conf <<'EOF_SYSCTL'
net.ipv4.ip_forward = 1
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv6.conf.all.forwarding = 0
EOF_SYSCTL

sysctl --system >/dev/null 2>&1 || true

# ---------------------------------------------------------------------
# Editable firewalld configuration
# ---------------------------------------------------------------------

log "Writing /etc/fw01-firewalld.conf"

cat > /etc/fw01-firewalld.conf <<EOF_CONF
# fw01 firewalld configuration.
# Edit toggles here, then run:
#   sudo systemctl restart fw01-firewalld-baseline

SCRIPT_VERSION="${SCRIPT_VERSION}"

WAN_IF="${WAN_IF}"
K8S_IF="${K8S_IF}"
DATA_IF="${DATA_IF}"
OPS_IF="${OPS_IF}"

ADMIN_CIDR="${ADMIN_CIDR}"
HOME_LAN_CIDR="${HOME_LAN_CIDR}"

K8S_NET="${K8S_NET}"
DATA_NET="${DATA_NET}"
OPS_NET="${OPS_NET}"
K8S_POD_CIDR="${K8S_POD_CIDR}"
K8S_SERVICE_CIDR="${K8S_SERVICE_CIDR}"

FW_K8S_IP="${FW_K8S_IP}"
FW_DATA_IP="${FW_DATA_IP}"
FW_OPS_IP="${FW_OPS_IP}"

K8S_CP1_IP="${K8S_CP1_IP}"
K8S_W1_IP="${K8S_W1_IP}"
K8S_W2_IP="${K8S_W2_IP}"
DB01_IP="${DB01_IP}"
OPS01_IP="${OPS01_IP}"

SSH_PORT="${SSH_PORT}"
K8S_API_PORT="${K8S_API_PORT}"
POSTGRES_PORT="${POSTGRES_PORT}"
NODE_EXPORTER_PORT="${NODE_EXPORTER_PORT}"
POSTGRES_EXPORTER_PORT="${POSTGRES_EXPORTER_PORT}"

K8S_APP_NODEPORT_HTTP="${K8S_APP_NODEPORT_HTTP}"
K8S_APP_NODEPORT_HTTPS="${K8S_APP_NODEPORT_HTTPS}"

PUBLIC_APP_HTTP_PORT="${PUBLIC_APP_HTTP_PORT}"
PUBLIC_APP_HTTPS_PORT="${PUBLIC_APP_HTTPS_PORT}"
PUBLIC_GRAFANA_PORT="${PUBLIC_GRAFANA_PORT}"
GRAFANA_TARGET_PORT="${GRAFANA_TARGET_PORT}"

ENABLE_K8S_TO_DB="${ENABLE_K8S_TO_DB}"
ENABLE_OPS_TO_APP="${ENABLE_OPS_TO_APP}"
ENABLE_OPS_TO_K8S_ADMIN="${ENABLE_OPS_TO_K8S_ADMIN}"
ENABLE_OPS_TO_DB_ADMIN="${ENABLE_OPS_TO_DB_ADMIN}"
ENABLE_OPS_TO_MONITORING="${ENABLE_OPS_TO_MONITORING}"
ENABLE_FW_NODE_EXPORTER="${ENABLE_FW_NODE_EXPORTER}"
ENABLE_APP_HTTP_FORWARD="${ENABLE_APP_HTTP_FORWARD}"
ENABLE_APP_HTTPS_FORWARD="${ENABLE_APP_HTTPS_FORWARD}"
ENABLE_GRAFANA_FORWARD="${ENABLE_GRAFANA_FORWARD}"
EOF_CONF

chmod 0644 /etc/fw01-firewalld.conf

# ---------------------------------------------------------------------
# Firewalld applier
# ---------------------------------------------------------------------

log "Writing /usr/local/sbin/fw01-apply-firewalld.sh"

cat > /usr/local/sbin/fw01-apply-firewalld.sh <<'EOF_APPLY'
#!/usr/bin/env bash
set -Eeuo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

LOG_FILE="/var/log/fw01-firewalld.log"

mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'echo "[ERROR] $(date -Is) line=${LINENO} exit_code=$?"' ERR

log() {
  echo "[fw01-firewalld] $(date -Is) $*"
}

# shellcheck disable=SC1091
source /etc/fw01-firewalld.conf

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

ensure_firewalld() {
  if ! command -v firewall-cmd >/dev/null 2>&1; then
    log "Installing firewalld"
    apt_wait
    apt-get update -y
    apt-get install -y firewalld
  fi

  systemctl disable --now ufw >/dev/null 2>&1 || true
  systemctl disable --now nftables >/dev/null 2>&1 || true
  systemctl disable --now fw01-router-firewall >/dev/null 2>&1 || true
  systemctl enable --now firewalld
}

zone_exists() {
  firewall-cmd --permanent --get-zones | tr ' ' '\n' | grep -qx "$1"
}

ensure_zone() {
  local zone="$1"

  if ! zone_exists "$zone"; then
    firewall-cmd --permanent --new-zone="$zone"
  fi
}

policy_exists() {
  firewall-cmd --permanent --get-policies | tr ' ' '\n' | grep -qx "$1"
}

ensure_policy() {
  local policy="$1"

  if ! firewall-cmd --help 2>/dev/null | grep -q -- '--new-policy'; then
    log "WARNING: firewalld policy API unavailable."
    return 1
  fi

  if ! policy_exists "$policy"; then
    firewall-cmd --permanent --new-policy="$policy"
  fi
}

delete_policy_if_exists() {
  local policy="$1"

  if policy_exists "$policy"; then
    firewall-cmd --permanent --delete-policy="$policy" || true
  fi
}

clear_zone() {
  local zone="$1"

  for svc in $(firewall-cmd --permanent --zone="$zone" --list-services); do
    firewall-cmd --permanent --zone="$zone" --remove-service="$svc" || true
  done

  for port in $(firewall-cmd --permanent --zone="$zone" --list-ports); do
    firewall-cmd --permanent --zone="$zone" --remove-port="$port" || true
  done

  while IFS= read -r rule; do
    [[ -z "$rule" ]] && continue
    firewall-cmd --permanent --zone="$zone" --remove-rich-rule="$rule" || true
  done < <(firewall-cmd --permanent --zone="$zone" --list-rich-rules || true)

  if firewall-cmd --permanent --zone="$zone" --query-masquerade >/dev/null 2>&1; then
    firewall-cmd --permanent --zone="$zone" --remove-masquerade || true
  fi
}

policy_accept() {
  local policy="$1"
  local ingress="$2"
  local egress="$3"

  ensure_policy "$policy" || return 0

  firewall-cmd --permanent --policy="$policy" --add-ingress-zone="$ingress" >/dev/null 2>&1 || true
  firewall-cmd --permanent --policy="$policy" --add-egress-zone="$egress" >/dev/null 2>&1 || true
  firewall-cmd --permanent --policy="$policy" --set-target=ACCEPT

  log "Policy ${policy}: ${ingress} -> ${egress} ACCEPT"
}

policy_drop() {
  local policy="$1"
  local ingress="$2"
  local egress="$3"

  ensure_policy "$policy" || return 1

  firewall-cmd --permanent --policy="$policy" --add-ingress-zone="$ingress" >/dev/null 2>&1 || true
  firewall-cmd --permanent --policy="$policy" --add-egress-zone="$egress" >/dev/null 2>&1 || true
  firewall-cmd --permanent --policy="$policy" --set-target=DROP
}

set_log_denied() {
  local current

  current="$(firewall-cmd --get-log-denied 2>/dev/null || true)"

  if [[ "$current" != "unicast" ]]; then
    firewall-cmd --set-log-denied=unicast || true
  fi

  if [[ -f /etc/firewalld/firewalld.conf ]]; then
    if grep -q '^LogDenied=' /etc/firewalld/firewalld.conf; then
      sed -i 's/^LogDenied=.*/LogDenied=unicast/' /etc/firewalld/firewalld.conf
    else
      echo 'LogDenied=unicast' >> /etc/firewalld/firewalld.conf
    fi
  fi
}

log "Applying fw01 firewalld baseline. version=${SCRIPT_VERSION:-unknown}"

sysctl -w net.ipv4.ip_forward=1 >/dev/null || true

ensure_firewalld

# Create zones.
ensure_zone lab-wan
ensure_zone lab-k8s
ensure_zone lab-data
ensure_zone lab-ops

firewall-cmd --reload

# Bind interfaces.
firewall-cmd --permanent --zone=lab-wan  --change-interface="$WAN_IF"
firewall-cmd --permanent --zone=lab-k8s  --change-interface="$K8S_IF"
firewall-cmd --permanent --zone=lab-data --change-interface="$DATA_IF"
firewall-cmd --permanent --zone=lab-ops  --change-interface="$OPS_IF"

# Default-deny zones.
for zone in lab-wan lab-k8s lab-data lab-ops; do
  firewall-cmd --permanent --zone="$zone" --set-target=DROP
  clear_zone "$zone"
done

# Host access to fw01.
firewall-cmd --permanent --zone=lab-wan \
  --add-rich-rule="rule family=\"ipv4\" source address=\"${ADMIN_CIDR}\" service name=\"ssh\" accept"

firewall-cmd --permanent --zone=lab-wan \
  --add-rich-rule='rule family="ipv4" port port="68" protocol="udp" accept' || true

firewall-cmd --permanent --zone=lab-ops \
  --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS_NET}\" service name=\"ssh\" accept"

if [[ "$ENABLE_FW_NODE_EXPORTER" == "true" ]]; then
  firewall-cmd --permanent --zone=lab-ops \
    --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS_NET}\" port port=\"${NODE_EXPORTER_PORT}\" protocol=\"tcp\" accept"
fi

# NAT for lab networks going out through WAN.
firewall-cmd --permanent --zone=lab-wan --add-masquerade

# Recreate policies managed by this script.
for policy in \
  k8s-to-wan \
  data-to-wan \
  ops-to-wan \
  ops-to-k8s-app \
  k8s-to-data-db \
  ops-to-k8s-admin \
  ops-to-data-admin \
  ops-to-monitoring
do
  delete_policy_if_exists "$policy"
done

# Always-on outbound policies.
policy_accept k8s-to-wan  lab-k8s  lab-wan
policy_accept data-to-wan lab-data lab-wan
policy_accept ops-to-wan  lab-ops  lab-wan

# OPS -> Kubernetes app NodePort.
# This is the key path for browser testing from ops01.
if [[ "$ENABLE_OPS_TO_APP" == "true" ]]; then
  if policy_drop ops-to-k8s-app lab-ops lab-k8s; then
    firewall-cmd --permanent --policy=ops-to-k8s-app \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${K8S_CP1_IP}\" port port=\"${K8S_APP_NODEPORT_HTTP}\" protocol=\"tcp\" accept"

    firewall-cmd --permanent --policy=ops-to-k8s-app \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${K8S_CP1_IP}\" port port=\"${K8S_APP_NODEPORT_HTTPS}\" protocol=\"tcp\" accept"
  fi
fi

# Kubernetes app -> PostgreSQL db01.
if [[ "$ENABLE_K8S_TO_DB" == "true" ]]; then
  if policy_drop k8s-to-data-db lab-k8s lab-data; then
    firewall-cmd --permanent --policy=k8s-to-data-db \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${K8S_NET}\" destination address=\"${DB01_IP}\" port port=\"${POSTGRES_PORT}\" protocol=\"tcp\" accept"

    firewall-cmd --permanent --policy=k8s-to-data-db \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${K8S_POD_CIDR}\" destination address=\"${DB01_IP}\" port port=\"${POSTGRES_PORT}\" protocol=\"tcp\" accept"
  fi
fi

# OPS -> K8S admin.
if [[ "$ENABLE_OPS_TO_K8S_ADMIN" == "true" ]]; then
  if policy_drop ops-to-k8s-admin lab-ops lab-k8s; then
    for node_ip in "$K8S_CP1_IP" "$K8S_W1_IP" "$K8S_W2_IP"; do
      firewall-cmd --permanent --policy=ops-to-k8s-admin \
        --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${node_ip}\" port port=\"${SSH_PORT}\" protocol=\"tcp\" accept"
    done

    firewall-cmd --permanent --policy=ops-to-k8s-admin \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${K8S_CP1_IP}\" port port=\"${K8S_API_PORT}\" protocol=\"tcp\" accept"

    # Also allow ops01 browser access to the app NodePorts here.
    # Needed because this is also a lab-ops -> lab-k8s DROP policy.
    firewall-cmd --permanent --policy=ops-to-k8s-admin \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${K8S_CP1_IP}\" port port=\"${K8S_APP_NODEPORT_HTTP}\" protocol=\"tcp\" accept"

    firewall-cmd --permanent --policy=ops-to-k8s-admin \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${K8S_CP1_IP}\" port port=\"${K8S_APP_NODEPORT_HTTPS}\" protocol=\"tcp\" accept"
  fi
fi

# OPS -> db01 admin.
if [[ "$ENABLE_OPS_TO_DB_ADMIN" == "true" ]]; then
  if policy_drop ops-to-data-admin lab-ops lab-data; then
    firewall-cmd --permanent --policy=ops-to-data-admin \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${DB01_IP}\" port port=\"${SSH_PORT}\" protocol=\"tcp\" accept"

    firewall-cmd --permanent --policy=ops-to-data-admin \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${DB01_IP}\" port port=\"${POSTGRES_PORT}\" protocol=\"tcp\" accept"
  fi
fi

# OPS -> exporters.
if [[ "$ENABLE_OPS_TO_MONITORING" == "true" ]]; then
  if policy_drop ops-to-monitoring lab-ops lab-k8s; then
    firewall-cmd --permanent --policy=ops-to-monitoring --add-egress-zone=lab-data >/dev/null 2>&1 || true

    # Also allow ops01 browser access to the app NodePorts here.
    # Needed because this is also a lab-ops -> lab-k8s DROP policy.
    firewall-cmd --permanent --policy=ops-to-monitoring \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${K8S_CP1_IP}\" port port=\"${K8S_APP_NODEPORT_HTTP}\" protocol=\"tcp\" accept"

    firewall-cmd --permanent --policy=ops-to-monitoring \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${K8S_CP1_IP}\" port port=\"${K8S_APP_NODEPORT_HTTPS}\" protocol=\"tcp\" accept"

    for node_ip in "$K8S_CP1_IP" "$K8S_W1_IP" "$K8S_W2_IP"; do
      firewall-cmd --permanent --policy=ops-to-monitoring \
        --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${node_ip}\" port port=\"${NODE_EXPORTER_PORT}\" protocol=\"tcp\" accept"
    done

    firewall-cmd --permanent --policy=ops-to-monitoring \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${DB01_IP}\" port port=\"${NODE_EXPORTER_PORT}\" protocol=\"tcp\" accept"

    firewall-cmd --permanent --policy=ops-to-monitoring \
      --add-rich-rule="rule family=\"ipv4\" source address=\"${OPS01_IP}\" destination address=\"${DB01_IP}\" port port=\"${POSTGRES_EXPORTER_PORT}\" protocol=\"tcp\" accept"
  fi
fi

# Optional WAN publishing.
if [[ "$ENABLE_APP_HTTP_FORWARD" == "true" ]]; then
  firewall-cmd --permanent --zone=lab-wan \
    --add-rich-rule="rule family=\"ipv4\" source address=\"${HOME_LAN_CIDR}\" forward-port port=\"${PUBLIC_APP_HTTP_PORT}\" protocol=\"tcp\" to-port=\"${K8S_APP_NODEPORT_HTTP}\" to-addr=\"${K8S_CP1_IP}\""
fi

if [[ "$ENABLE_APP_HTTPS_FORWARD" == "true" ]]; then
  firewall-cmd --permanent --zone=lab-wan \
    --add-rich-rule="rule family=\"ipv4\" source address=\"${HOME_LAN_CIDR}\" forward-port port=\"${PUBLIC_APP_HTTPS_PORT}\" protocol=\"tcp\" to-port=\"${K8S_APP_NODEPORT_HTTPS}\" to-addr=\"${K8S_CP1_IP}\""
fi

if [[ "$ENABLE_GRAFANA_FORWARD" == "true" ]]; then
  firewall-cmd --permanent --zone=lab-wan \
    --add-rich-rule="rule family=\"ipv4\" source address=\"${ADMIN_CIDR}\" forward-port port=\"${PUBLIC_GRAFANA_PORT}\" protocol=\"tcp\" to-port=\"${GRAFANA_TARGET_PORT}\" to-addr=\"${OPS01_IP}\""
fi

set_log_denied
firewall-cmd --reload

cat > /root/fw01-firewalld-summary.txt <<EOF_SUMMARY
fw01 firewalld summary generated at $(date -Is)

Version:
  ${SCRIPT_VERSION:-unknown}

Interfaces:
  WAN  ${WAN_IF}
  K8S  ${K8S_IF}   ${FW_K8S_IP}/24
  DATA ${DATA_IF}  ${FW_DATA_IP}/24
  OPS  ${OPS_IF}   ${FW_OPS_IP}/24

Zones:
  lab-wan  -> ${WAN_IF}
  lab-k8s  -> ${K8S_IF}
  lab-data -> ${DATA_IF}
  lab-ops  -> ${OPS_IF}

Always enabled:
  K8S  -> WAN
  DATA -> WAN
  OPS  -> WAN
  NAT masquerade on WAN

Open on fw01 itself:
  WAN: SSH from ${ADMIN_CIDR}
  OPS: SSH from ${OPS_NET}
  K8S: none
  DATA: none

Optional flows:
  OPS -> app NodePort:       ${ENABLE_OPS_TO_APP}
  K8S -> db01 PostgreSQL:    ${ENABLE_K8S_TO_DB}
  OPS -> K8S admin:          ${ENABLE_OPS_TO_K8S_ADMIN}
  OPS -> db01 admin:         ${ENABLE_OPS_TO_DB_ADMIN}
  OPS -> monitoring:         ${ENABLE_OPS_TO_MONITORING}
  WAN -> app HTTP:           ${ENABLE_APP_HTTP_FORWARD}
  WAN -> app HTTPS:          ${ENABLE_APP_HTTPS_FORWARD}
  WAN -> Grafana:            ${ENABLE_GRAFANA_FORWARD}

Expected app experiment path after enabling:
  ops01 ${OPS01_IP}
    -> k8s-cp1 ${K8S_CP1_IP}:${K8S_APP_NODEPORT_HTTP}
    -> Flask /login honeypot
    -> db01 ${DB01_IP}:${POSTGRES_PORT}
EOF_SUMMARY

chmod 0600 /root/fw01-firewalld-summary.txt

log "Active zones:"
firewall-cmd --get-active-zones || true

log "Policies:"
firewall-cmd --get-policies || true
firewall-cmd --get-active-policies || true

log "fw01 firewalld baseline applied successfully"
EOF_APPLY

chmod 0755 /usr/local/sbin/fw01-apply-firewalld.sh

# ---------------------------------------------------------------------
# Validation helper
# ---------------------------------------------------------------------

log "Writing /usr/local/sbin/fw01-lab-check.sh"

cat > /usr/local/sbin/fw01-lab-check.sh <<'EOF_CHECK'
#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

policy_exists() {
  firewall-cmd --get-policies | tr ' ' '\n' | grep -qx "$1"
}

echo "=== interfaces ==="
ip -br addr || true

echo
echo "=== routes ==="
ip route || true

echo
echo "=== forwarding ==="
sysctl net.ipv4.ip_forward || true

echo
echo "=== firewalld ==="
systemctl status firewalld --no-pager || true
firewall-cmd --state || true

echo
echo "=== active zones ==="
firewall-cmd --get-active-zones || true

echo
echo "=== custom zones ==="
for zone in lab-wan lab-k8s lab-data lab-ops; do
  echo
  echo "--- ${zone} ---"
  firewall-cmd --zone="${zone}" --list-all || true
done

echo
echo "=== policies ==="
firewall-cmd --get-policies || true
firewall-cmd --get-active-policies || true

for policy in \
  k8s-to-wan \
  data-to-wan \
  ops-to-wan \
  ops-to-k8s-app \
  k8s-to-data-db \
  ops-to-k8s-admin \
  ops-to-data-admin \
  ops-to-monitoring
do
  echo
  echo "--- ${policy} ---"
  if policy_exists "$policy"; then
    firewall-cmd --info-policy="$policy" || true
  else
    echo "Not configured. OK if disabled."
  fi
done

echo
echo "=== toggles ==="
grep '^ENABLE_' /etc/fw01-firewalld.conf || true

echo
echo "=== summary ==="
sudo cat /root/fw01-firewalld-summary.txt || true

echo
echo "=== recent logs ==="
sudo tail -n 80 /var/log/fw01-guest-customization.log || true
sudo tail -n 160 /var/log/fw01-firewalld.log || true
EOF_CHECK

chmod 0755 /usr/local/sbin/fw01-lab-check.sh

# ---------------------------------------------------------------------
# systemd service
# ---------------------------------------------------------------------

log "Writing fw01-firewalld-baseline systemd service"

cat > /etc/systemd/system/fw01-firewalld-baseline.service <<'EOF_SERVICE'
[Unit]
Description=fw01 firewalld router baseline
Wants=network-online.target
After=network-online.target
ConditionPathExists=/etc/fw01-firewalld.conf

[Service]
Type=oneshot
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/usr/local/sbin/fw01-apply-firewalld.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF_SERVICE

systemctl daemon-reload
systemctl enable fw01-firewalld-baseline.service

log "Applying firewall baseline now"

if ! systemctl restart fw01-firewalld-baseline.service; then
  log "WARNING: firewalld baseline failed now; it will retry on next boot."
fi

cat > /etc/motd <<'EOF_MOTD'
fw01 - Ubuntu/firewalld router for the vSphere lab

Useful commands:
  sudo fw01-lab-check.sh
  sudo systemctl status fw01-firewalld-baseline
  sudo systemctl restart fw01-firewalld-baseline
  sudo firewall-cmd --get-active-zones
  sudo firewall-cmd --get-policies
  sudo cat /root/fw01-firewalld-summary.txt
  ip -br addr
  ip route
EOF_MOTD

log "Post-customization finished successfully."
exit 0

