#!/usr/bin/env bash
set -Eeuo pipefail

# =====================================================================
# k8s-cp1 guest customization
#
# Role:
#   k8s-cp1 is the Kubernetes control-plane VM and app host.
#
# Network:
#   K8S-NET
#   IP:      10.10.10.10/24
#   Gateway: 10.10.10.1 = fw01 K8S interface
#
# Existing lab machines:
#   fw01:
#     - router/firewall
#     - K8S gateway: 10.10.10.1
#     - allows K8S -> db01:5432
#
#   db01:
#     - PostgreSQL on 10.10.20.10:5432
#     - database: rbac_lab
#     - user: rbac_app
#
# Kubernetes choice:
#   This VM uses k3s, not kubeadm.
#
#   Therefore:
#     - Docker is not required.
#     - External containerd is not required.
#     - Separate CNI installation is not required.
#     - k3s bundled containerd and Flannel are used.
#
# App deployment:
#   - clone public repo
#   - generate private k8s/01-secret.yaml locally
#   - run repo deploy script
#   - repo deploy script builds with Buildah and imports into k3s containerd
#
# VMware DeployPkg behavior:
#   - precustomization: exit cleanly
#   - postcustomization: configure VM and start bootstrap in background
# =====================================================================

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

SCRIPT_VERSION="2026-05-12-k8s-cp1-k3s-buildah-containerd"
PHASE="${1:-postcustomization}"
LOG_FILE="/var/log/k8s-cp1-guest-customization.log"

mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'rc=$?; echo "[ERROR] $(date -Is) phase=${PHASE} line=${LINENO} exit_code=${rc}"; exit ${rc}' ERR

log() {
  echo "[k8s-cp1-customization] $(date -Is) $*"
}

if [[ "${EUID}" -ne 0 ]]; then
  echo "This script must run as root. VMware customization normally runs it as root."
  exit 1
fi

log "Started. version=${SCRIPT_VERSION} phase=${PHASE}"

case "${PHASE}" in
  precustomization)
    log "precustomization phase detected; exiting successfully."
    exit 0
    ;;
  postcustomization|"")
    log "postcustomization phase detected; configuring k8s-cp1."
    ;;
  *)
    log "Unknown phase '${PHASE}'; continuing as postcustomization."
    ;;
esac

# ---------------------------------------------------------------------
# Lab constants
# ---------------------------------------------------------------------

HOSTNAME_SHORT="k8s-cp1"
HOSTNAME_FQDN="k8s-cp1.lab.local"
LAB_DOMAIN="lab.local"

K8S_IP="10.10.10.10"
K8S_CIDR="10.10.10.10/24"
K8S_GATEWAY="10.10.10.1"
DNS_SERVERS="1.1.1.1,8.8.8.8"

FW01_K8S_IP="10.10.10.1"
DB01_IP="10.10.20.10"
OPS01_IP="10.10.30.10"

K8S_POD_CIDR="10.42.0.0/16"
K8S_SERVICE_CIDR="10.43.0.0/16"
K3S_NODE_NAME="k8s-cp1"

APP_REPO_URL="https://github.com/GiliFaibish1999/flask-rbac-tictactoe-k8s.git"
APP_BRANCH="main"
APP_BASE_DIR="/opt/rbac-lab"
APP_DIR="${APP_BASE_DIR}/flask-rbac-tictactoe-k8s"

APP_NAMESPACE="rbac-lab"
APP_NODEPORT_HTTP="30080"
APP_URL="http://${K8S_IP}:${APP_NODEPORT_HTTP}"

# Lab-only generated secret values.
# These are written only to k8s-cp1 and are not stored in the public repo.
APP_SECRET_KEY="rbac-lab-change-me-later"
APP_DATABASE_URL="postgresql+psycopg2://rbac_app:LabPass123@10.10.20.10:5432/rbac_lab"
APP_ADMIN_USERNAME="admin"
APP_ADMIN_EMAIL="admin@example.com"
APP_ADMIN_PASSWORD="admin123"

# ---------------------------------------------------------------------
# Host/network helper functions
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

detect_k8s_interface() {
  K8S_IF="$(ip -o -4 addr show | awk -v ip="${K8S_IP}" '$4 ~ "^" ip "/" { print $2; exit }' || true)"

  if [[ -n "${K8S_IF:-}" ]]; then
    return 0
  fi

  K8S_IF="$(all_vm_nics | head -n1 || true)"
  [[ -n "${K8S_IF:-}" ]]
}

write_netplan() {
  log "Writing /etc/netplan/99-k8s-cp1.yaml for ${K8S_IF}"

  mkdir -p /etc/netplan/k8s-cp1-backup

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    -exec cp -a {} /etc/netplan/k8s-cp1-backup/ \; || true

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    ! -name '99-k8s-cp1.yaml' \
    -exec sh -c 'mv "$1" "$1.disabled-by-k8s-cp1"' _ {} \; || true

  cat > /etc/netplan/99-k8s-cp1.yaml <<EOF_NETPLAN
network:
  version: 2
  renderer: networkd
  ethernets:
    ${K8S_IF}:
      dhcp4: false
      addresses:
        - ${K8S_CIDR}
      routes:
        - to: default
          via: ${K8S_GATEWAY}
      nameservers:
        addresses: [${DNS_SERVERS}]
        search: [${LAB_DOMAIN}]
EOF_NETPLAN

  chmod 0600 /etc/netplan/99-k8s-cp1.yaml
}

apply_netplan() {
  log "Applying netplan"

  ip link set "${K8S_IF}" up || true
  netplan generate
  netplan apply || log "WARNING: netplan apply returned non-zero. Continuing for diagnostics."

  sleep 5

  log "Network state after netplan:"
  ip -br addr || true
  ip route || true
}

write_hosts_entries() {
  log "Writing /etc/hosts lab entries"

  sed -i '/# lab static hosts begin/,/# lab static hosts end/d' /etc/hosts || true

  cat >> /etc/hosts <<EOF_HOSTS

# lab static hosts begin
10.10.10.1    fw01-k8s fw01-k8s.lab.local
10.10.10.10   k8s-cp1 k8s-cp1.lab.local
10.10.20.10   db01 db01.lab.local
10.10.30.10   ops01 ops01.lab.local
# lab static hosts end
EOF_HOSTS
}

write_k8s_config() {
  log "Writing /etc/k8s-cp1-lab.conf"

  cat > /etc/k8s-cp1-lab.conf <<EOF_CONF
SCRIPT_VERSION="${SCRIPT_VERSION}"

K8S_IF="${K8S_IF}"
K8S_IP="${K8S_IP}"
K8S_CIDR="${K8S_CIDR}"
K8S_GATEWAY="${K8S_GATEWAY}"
K8S_POD_CIDR="${K8S_POD_CIDR}"
K8S_SERVICE_CIDR="${K8S_SERVICE_CIDR}"
K3S_NODE_NAME="${K3S_NODE_NAME}"

FW01_K8S_IP="${FW01_K8S_IP}"
DB01_IP="${DB01_IP}"
OPS01_IP="${OPS01_IP}"

APP_REPO_URL="${APP_REPO_URL}"
APP_BRANCH="${APP_BRANCH}"
APP_BASE_DIR="${APP_BASE_DIR}"
APP_DIR="${APP_DIR}"
APP_NAMESPACE="${APP_NAMESPACE}"
APP_NODEPORT_HTTP="${APP_NODEPORT_HTTP}"
APP_URL="${APP_URL}"

APP_SECRET_KEY="${APP_SECRET_KEY}"
APP_DATABASE_URL="${APP_DATABASE_URL}"
APP_ADMIN_USERNAME="${APP_ADMIN_USERNAME}"
APP_ADMIN_EMAIL="${APP_ADMIN_EMAIL}"
APP_ADMIN_PASSWORD="${APP_ADMIN_PASSWORD}"
EOF_CONF

  chmod 0600 /etc/k8s-cp1-lab.conf
}

# ---------------------------------------------------------------------
# Bootstrap script
# ---------------------------------------------------------------------

write_bootstrap_script() {
  log "Writing /usr/local/sbin/k8s-cp1-bootstrap.sh"

  cat > /usr/local/sbin/k8s-cp1-bootstrap.sh <<'EOF_BOOTSTRAP'
#!/usr/bin/env bash
set -Eeuo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
export KUBECONFIG="/etc/rancher/k3s/k3s.yaml"

LOG_FILE="/var/log/k8s-cp1-bootstrap.log"
mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'rc=$?; echo "[ERROR] $(date -Is) line=${LINENO} exit_code=${rc}"; exit ${rc}' ERR

log() {
  echo "[k8s-cp1-bootstrap] $(date -Is) $*"
}

source /etc/k8s-cp1-lab.conf

BOOTSTRAP_MARKER="/var/lib/k8s-cp1-bootstrap.done"

apt_wait() {
  command -v fuser >/dev/null 2>&1 || return 0

  for attempt in $(seq 1 120); do
    if ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 && \
       ! fuser /var/lib/dpkg/lock >/dev/null 2>&1 && \
       ! fuser /var/cache/apt/archives/lock >/dev/null 2>&1; then
      return 0
    fi

    log "Waiting for apt/dpkg locks... attempt ${attempt}/120"
    sleep 5
  done

  log "ERROR: timed out waiting for apt/dpkg locks"
  fuser -v /var/lib/dpkg/lock-frontend || true
  fuser -v /var/lib/dpkg/lock || true
  fuser -v /var/cache/apt/archives/lock || true
  return 1
}

install_base_packages() {
  log "Installing base packages"

  apt_wait
  apt-get update -y

  # unattended-upgrades can take the dpkg lock after apt update finishes.
  apt_wait

  apt-get install -y \
    buildah \
    ca-certificates \
    cloud-guest-utils \
    curl \
    dnsutils \
    fuse-overlayfs \
    git \
    iproute2 \
    jq \
    net-tools \
    netcat-openbsd \
    netplan.io \
    open-vm-tools \
    openssh-server \
    prometheus-node-exporter \
    python3 \
    psmisc \
    slirp4netns \
    tcpdump \
    traceroute \
    uidmap

  systemctl enable --now ssh || true
  systemctl enable --now open-vm-tools || true
  systemctl enable --now prometheus-node-exporter || true
}

grow_root_filesystem() {
  log "Checking root filesystem size"

  local root_src
  local root_disk
  local root_part

  root_src="$(findmnt -n -o SOURCE / || true)"
  log "Root filesystem source: ${root_src}"

  if [[ "${root_src}" =~ ^/dev/ ]]; then
    root_disk="$(lsblk -no PKNAME "${root_src}" 2>/dev/null | head -n1 || true)"
    root_part="$(lsblk -no PARTN "${root_src}" 2>/dev/null | head -n1 || true)"

    if [[ -n "${root_disk}" && -n "${root_part}" ]] && command -v growpart >/dev/null 2>&1; then
      log "Growing partition /dev/${root_disk} partition ${root_part}"
      growpart "/dev/${root_disk}" "${root_part}" || true
    fi

    log "Growing root filesystem"
    resize2fs "${root_src}" || true
    xfs_growfs / || true
  fi

  df -h /
}

prepare_kubernetes_host() {
  log "Preparing host for Kubernetes"

  swapoff -a || true
  sed -i.bak '/[[:space:]]swap[[:space:]]/ s/^/#/' /etc/fstab || true

  cat > /etc/modules-load.d/k8s.conf <<'EOF_MODULES'
overlay
br_netfilter
EOF_MODULES

  modprobe overlay || true
  modprobe br_netfilter || true

  cat > /etc/sysctl.d/99-kubernetes.conf <<'EOF_SYSCTL'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF_SYSCTL

  sysctl --system >/dev/null || true
}

install_k3s() {
  log "Installing/starting k3s server"

  if ! command -v k3s >/dev/null 2>&1; then
    curl -sfL https://get.k3s.io | \
      INSTALL_K3S_CHANNEL="stable" \
      INSTALL_K3S_EXEC="server \
        --node-name ${K3S_NODE_NAME} \
        --node-ip ${K8S_IP} \
        --advertise-address ${K8S_IP} \
        --tls-san ${K8S_IP} \
        --tls-san k8s-cp1.lab.local \
        --cluster-cidr ${K8S_POD_CIDR} \
        --service-cidr ${K8S_SERVICE_CIDR} \
        --flannel-iface ${K8S_IF} \
        --write-kubeconfig-mode 0644 \
        --disable traefik" \
      sh -
  else
    log "k3s already installed"
  fi

  systemctl enable --now k3s
}

configure_kubectl_for_gili() {
  log "Preparing kubeconfig for user gili"

  if id gili >/dev/null 2>&1; then
    mkdir -p /home/gili/.kube
    cp /etc/rancher/k3s/k3s.yaml /home/gili/.kube/config
    chown -R gili:gili /home/gili/.kube
    chmod 0600 /home/gili/.kube/config
  fi

  ln -sf /usr/local/bin/kubectl /usr/local/bin/k || true
}

wait_for_kubernetes_api() {
  log "Waiting for Kubernetes API"

  for attempt in $(seq 1 90); do
    if kubectl get nodes >/dev/null 2>&1; then
      kubectl get nodes -o wide || true
      return 0
    fi

    log "Waiting for Kubernetes API... attempt ${attempt}/90"
    sleep 5
  done

  log "ERROR: Kubernetes API did not become ready"
  return 1
}

write_summary() {
  log "Writing /root/k8s-cp1-summary.txt"

  cat > /root/k8s-cp1-summary.txt <<EOF_SUMMARY
k8s-cp1 summary generated at $(date -Is)

Version:
  ${SCRIPT_VERSION}

Network:
  interface: ${K8S_IF}
  ip:        ${K8S_CIDR}
  gateway:   ${K8S_GATEWAY}

Kubernetes:
  distro:       k3s
  runtime:      k3s bundled containerd
  CNI:          k3s default Flannel
  node name:    ${K3S_NODE_NAME}
  node IP:      ${K8S_IP}
  pod CIDR:     ${K8S_POD_CIDR}
  service CIDR: ${K8S_SERVICE_CIDR}
  API server:   https://${K8S_IP}:6443

App repo:
  ${APP_REPO_URL}
  branch: ${APP_BRANCH}

App path:
  ${APP_DIR}

App URLs:
  ${APP_URL}/login
  ${APP_URL}/loguser
  ${APP_URL}/admin
  ${APP_URL}/admin/honeypot
  ${APP_URL}/games
  ${APP_URL}/metrics

Database target:
  PostgreSQL db01: ${DB01_IP}:5432

Future worker token:
  sudo cat /var/lib/rancher/k3s/server/node-token

Useful commands:
  sudo k8s-cp1-lab-check.sh
  kubectl get nodes -o wide
  kubectl get pods -A
  kubectl -n rbac-lab get all -o wide
  sudo systemctl status k3s
  sudo tail -n 220 /var/log/rbac-app-deploy.log
EOF_SUMMARY

  chmod 0600 /root/k8s-cp1-summary.txt
}

main() {
  if [[ -f "$BOOTSTRAP_MARKER" ]]; then
    log "Bootstrap marker exists; checking current state and exiting."
    systemctl is-active k3s || true
    kubectl get nodes -o wide || true
    exit 0
  fi

  log "Starting k8s-cp1 bootstrap"

  install_base_packages
  grow_root_filesystem
  prepare_kubernetes_host
  install_k3s
  configure_kubectl_for_gili
  wait_for_kubernetes_api

  log "Checking db01 PostgreSQL reachability"
  nc -zv -w 5 "${DB01_IP}" 5432 || log "WARNING: db01:5432 is not reachable yet"

  log "Deploying RBAC Honeypot app from GitHub"
  /usr/local/sbin/rbac-app-deploy-from-github.sh

  write_summary
  mkdir -p /var/lib
  touch "$BOOTSTRAP_MARKER"

  log "k8s-cp1 bootstrap completed successfully"
}

main "$@"
EOF_BOOTSTRAP

  chmod 0755 /usr/local/sbin/k8s-cp1-bootstrap.sh
}

# ---------------------------------------------------------------------
# App deploy wrapper
# ---------------------------------------------------------------------

write_app_deploy_script() {
  log "Writing /usr/local/sbin/rbac-app-deploy-from-github.sh"

  cat > /usr/local/sbin/rbac-app-deploy-from-github.sh <<'EOF_APPDEPLOY'
#!/usr/bin/env bash
set -Eeuo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
export KUBECONFIG="/etc/rancher/k3s/k3s.yaml"

export BUILDAH_ISOLATION="${BUILDAH_ISOLATION:-chroot}"
export STORAGE_DRIVER="${STORAGE_DRIVER:-vfs}"

LOG_FILE="/var/log/rbac-app-deploy.log"
mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'rc=$?; echo "[ERROR] $(date -Is) line=${LINENO} exit_code=${rc}"; exit ${rc}' ERR

log() {
  echo "[rbac-app-deploy-wrapper] $(date -Is) $*"
}

source /etc/k8s-cp1-lab.conf

wait_for_k3s() {
  log "Waiting for k3s API"

  for attempt in $(seq 1 90); do
    if kubectl get nodes >/dev/null 2>&1; then
      kubectl get nodes -o wide || true
      return 0
    fi

    log "Waiting for k3s API... attempt ${attempt}/90"
    sleep 5
  done

  log "ERROR: Kubernetes API did not become ready"
  return 1
}

clone_or_update_repo() {
  log "Cloning/updating app repo: ${APP_REPO_URL}"

  mkdir -p "${APP_BASE_DIR}"

  git config --system --add safe.directory "${APP_DIR}" || true

  if [[ -d "${APP_DIR}/.git" ]]; then
    git -C "${APP_DIR}" fetch origin "${APP_BRANCH}"
    git -C "${APP_DIR}" reset --hard "origin/${APP_BRANCH}"
  else
    rm -rf "${APP_DIR}"
    git clone --branch "${APP_BRANCH}" "${APP_REPO_URL}" "${APP_DIR}"
  fi

  chown -R gili:gili "${APP_BASE_DIR}" 2>/dev/null || true

  git config --system --add safe.directory "${APP_DIR}" || true
}

write_secret_file() {
  log "Writing private Kubernetes secret: ${APP_DIR}/k8s/01-secret.yaml"

  mkdir -p "${APP_DIR}/k8s"

  cat > "${APP_DIR}/k8s/01-secret.yaml" <<EOF_SECRET
apiVersion: v1
kind: Secret
metadata:
  name: rbac-app-secret
  namespace: ${APP_NAMESPACE}
type: Opaque
stringData:
  SECRET_KEY: "${APP_SECRET_KEY}"
  DATABASE_URL: "${APP_DATABASE_URL}"
  ADMIN_USERNAME: "${APP_ADMIN_USERNAME}"
  ADMIN_EMAIL: "${APP_ADMIN_EMAIL}"
  ADMIN_PASSWORD: "${APP_ADMIN_PASSWORD}"
EOF_SECRET

  chmod 0600 "${APP_DIR}/k8s/01-secret.yaml"
}

preflight_repo() {
  log "Running repo preflight checks"

  cd "${APP_DIR}"

  test -f Dockerfile
  test -f requirements.txt
  test -f deploy/rbac-app-deploy.sh
  test -f scripts/init_db.py
  test -f k8s/00-namespace.yaml
  test -f k8s/01-secret.yaml
  test -f k8s/02-configmap.yaml
  test -f k8s/03-db-init-job.yaml
  test -f k8s/04-deployment.yaml
  test -f k8s/05-service-nodeport.yaml
  test -f k8s/06-cleanup-cronjob.yaml

  bash -n deploy/rbac-app-deploy.sh
  [[ ! -f deploy/rbac-app-check.sh ]] || bash -n deploy/rbac-app-check.sh

  python3 - <<'PY'
from pathlib import Path
files = [
    "config.py",
    "run.py",
    "wsgi.py",
    "scripts/init_db.py",
    "scripts/cleanup_old_data.py",
    "scripts/create_admin.py",
]
for name in files:
    path = Path(name)
    if path.exists():
        compile(path.read_text(), str(path), "exec")
print("python syntax ok")
PY

  kubectl apply --dry-run=client --validate=false -f k8s/00-namespace.yaml
  kubectl apply --dry-run=client --validate=false -f k8s/01-secret.yaml
  kubectl apply --dry-run=client --validate=false -f k8s/02-configmap.yaml
  kubectl apply --dry-run=client --validate=false -f k8s/03-db-init-job.yaml
  kubectl apply --dry-run=client --validate=false -f k8s/04-deployment.yaml
  kubectl apply --dry-run=client --validate=false -f k8s/05-service-nodeport.yaml
  kubectl apply --dry-run=client --validate=false -f k8s/06-cleanup-cronjob.yaml

  if [[ -f k8s/07-network-test-pod.yaml ]]; then
    kubectl apply --dry-run=client --validate=false -f k8s/07-network-test-pod.yaml
  fi

  log "Repo preflight passed"
}

run_repo_deploy_script() {
  log "Running repo deployment script"

  cd "${APP_DIR}"
  chmod +x deploy/*.sh || true

  APP_DIR="${APP_DIR}" \
  APP_URL="${APP_URL}" \
  NAMESPACE="${APP_NAMESPACE}" \
  bash deploy/rbac-app-deploy.sh
}

validate_app() {
  log "Validating app endpoints"

  kubectl -n "${APP_NAMESPACE}" get all -o wide || true
  kubectl -n "${APP_NAMESPACE}" get pods -o wide || true
  kubectl -n "${APP_NAMESPACE}" get svc || true

  for attempt in $(seq 1 60); do
    if curl -fsS "${APP_URL}/healthz" >/dev/null 2>&1; then
      break
    fi

    log "Waiting for app healthz... attempt ${attempt}/60"
    sleep 5
  done

  echo "--- healthz ---"
  curl -fsS "${APP_URL}/healthz"
  echo

  echo "--- readyz ---"
  curl -fsS "${APP_URL}/readyz"
  echo

  echo "--- login headers ---"
  curl -Is "${APP_URL}/login" | head || true
  echo

  echo "--- real login headers ---"
  curl -Is "${APP_URL}/loguser" | head || true
  echo

  echo "--- metrics sample ---"
  curl -fsS "${APP_URL}/metrics" | head || true
  echo

  log "Expected app URLs:"
  log "  Honeypot login: ${APP_URL}/login"
  log "  Real login:     ${APP_URL}/loguser"
  log "  Admin:          ${APP_URL}/admin"
  log "  Honeypot admin: ${APP_URL}/admin/honeypot"
  log "  Games:          ${APP_URL}/games"
  log "  Metrics:        ${APP_URL}/metrics"
}

wait_for_k3s
clone_or_update_repo
write_secret_file
preflight_repo
run_repo_deploy_script
validate_app

log "rbac app deployment completed"
EOF_APPDEPLOY

  chmod 0755 /usr/local/sbin/rbac-app-deploy-from-github.sh
}

write_bootstrap_service() {
  log "Writing k8s-cp1-bootstrap systemd service"

  cat > /etc/systemd/system/k8s-cp1-bootstrap.service <<'EOF_SERVICE'
[Unit]
Description=k8s-cp1 k3s and app bootstrap
Wants=network-online.target
After=network-online.target
ConditionPathExists=/etc/k8s-cp1-lab.conf
StartLimitIntervalSec=1200
StartLimitBurst=5

[Service]
Type=oneshot
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/usr/local/sbin/k8s-cp1-bootstrap.sh
RemainAfterExit=yes
Restart=on-failure
RestartSec=60

[Install]
WantedBy=multi-user.target
EOF_SERVICE

  systemctl daemon-reload
  systemctl enable k8s-cp1-bootstrap.service
}

write_check_script() {
  log "Writing /usr/local/sbin/k8s-cp1-lab-check.sh"

  cat > /usr/local/sbin/k8s-cp1-lab-check.sh <<'EOF_CHECK'
#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export KUBECONFIG="/etc/rancher/k3s/k3s.yaml"

source /etc/k8s-cp1-lab.conf

echo "=== interfaces ==="
ip -br addr || true

echo
echo "=== routes ==="
ip route || true

echo
echo "=== services ==="
systemctl status ssh --no-pager || true
systemctl status prometheus-node-exporter --no-pager || true
systemctl status k8s-cp1-bootstrap --no-pager || true
systemctl status k3s --no-pager || true

echo
echo "=== listening ports ==="
ss -lntp || true

echo
echo "=== kubernetes nodes ==="
kubectl get nodes -o wide || true

echo
echo "=== kubernetes pods all namespaces ==="
kubectl get pods -A -o wide || true

echo
echo "=== rbac-lab namespace ==="
kubectl -n "${APP_NAMESPACE}" get all -o wide || true

echo
echo "=== k3s imported image ==="
k3s ctr -n k8s.io images ls | grep "rbac-lab-web" || true

echo
echo "=== db01 route/listener check ==="
echo "Expected DB: ${DB01_IP}:5432"
nc -zv -w 5 "${DB01_IP}" 5432 || true

echo
echo "=== app endpoints ==="
echo "Honeypot login: ${APP_URL}/login"
echo "Real login:     ${APP_URL}/loguser"
echo "Admin:          ${APP_URL}/admin"
echo "Honeypot admin: ${APP_URL}/admin/honeypot"
echo "Games:          ${APP_URL}/games"
echo "Metrics:        ${APP_URL}/metrics"

echo
echo "--- healthz ---"
curl -fsS "${APP_URL}/healthz" || true

echo
echo "--- readyz ---"
curl -fsS "${APP_URL}/readyz" || true

echo
echo "--- login page HTTP check ---"
curl -Is "${APP_URL}/login" | head || true

echo
echo "--- real login page HTTP check ---"
curl -Is "${APP_URL}/loguser" | head || true

echo
echo "--- metrics sample ---"
curl -fsS "${APP_URL}/metrics" | head || true

echo
echo "=== gateway route check ==="
echo "Default gateway should be ${K8S_GATEWAY}"
ip route | grep "default via ${K8S_GATEWAY}" || true

echo
echo "=== app repo ==="
if [[ -d "${APP_DIR}" ]]; then
  git config --system --add safe.directory "${APP_DIR}" || true
  cd "${APP_DIR}"
  pwd
  git remote -v || true
  git rev-parse HEAD || true
  git status --short || true
  wc -l deploy/rbac-app-deploy.sh scripts/init_db.py k8s/*.yaml Dockerfile requirements.txt vm-req.txt 2>/dev/null || true
else
  echo "App repo not cloned yet: ${APP_DIR}"
fi

echo
echo "=== generated secret exists ==="
sudo test -f "${APP_DIR}/k8s/01-secret.yaml" && echo "local secret exists" || echo "local secret missing"

echo
echo "=== summary ==="
sudo cat /root/k8s-cp1-summary.txt || true

echo
echo "=== recent bootstrap log ==="
sudo tail -n 220 /var/log/k8s-cp1-bootstrap.log || true

echo
echo "=== recent app deployment log ==="
sudo tail -n 260 /var/log/rbac-app-deploy.log || true
EOF_CHECK

  chmod 0755 /usr/local/sbin/k8s-cp1-lab-check.sh
}

# ---------------------------------------------------------------------
# Main customization flow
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

log "Detecting K8S interface"

detect_k8s_interface || {
  log "ERROR: could not detect K8S interface"
  exit 1
}

log "Detected K8S interface: ${K8S_IF}"

write_netplan
apply_netplan
write_hosts_entries
write_k8s_config
write_app_deploy_script
write_bootstrap_script
write_bootstrap_service
write_check_script

cat > /etc/motd <<'EOF_MOTD'
k8s-cp1 - k3s control-plane and Flask RBAC Honeypot app host

Useful commands:
  sudo k8s-cp1-lab-check.sh
  sudo journalctl -u k8s-cp1-bootstrap -f
  kubectl get nodes -o wide
  kubectl get pods -A
  kubectl -n rbac-lab get all -o wide
  sudo /usr/local/sbin/rbac-app-deploy-from-github.sh
  sudo cat /root/k8s-cp1-summary.txt
EOF_MOTD

log "Starting k3s + app bootstrap service in background"
systemctl start k8s-cp1-bootstrap.service --no-block || true

log "k8s-cp1 guest customization finished successfully. Bootstrap continues in the background."
exit 0
