#!/usr/bin/env bash
set -Eeuo pipefail

# =====================================================================
# ops01 guest customization
#
# Role:
#   ops01 is the lightweight GUI operations and browser-testing VM.
#
# Network:
#   OPS-NET
#   IP:      10.10.30.10/24
#   Gateway: 10.10.30.1 = fw01 OPS interface
#
# Purpose:
#   - provide lightweight GUI browser access to the Flask RBAC app
#   - test honeypot route /login from a separate VM
#   - test real login route /loguser from a separate VM
#   - provide kubectl, psql, curl, and network troubleshooting tools
#
# Important:
#   ops01 is NOT a Kubernetes node.
#   ops01 is NOT the database.
#   ops01 is NOT the firewall.
#
# VMware DeployPkg behavior:
#   This script may run twice:
#     1. precustomization
#     2. postcustomization
#
#   precustomization exits successfully.
#   postcustomization configures the VM and starts a background bootstrap
#   service so VMware customization does not time out while GUI packages install.
# =====================================================================

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

SCRIPT_VERSION="2026-05-12-ops01-light-gui"
PHASE="${1:-postcustomization}"
LOG_FILE="/var/log/ops01-guest-customization.log"

mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'rc=$?; echo "[ERROR] $(date -Is) phase=${PHASE} line=${LINENO} exit_code=${rc}"; exit ${rc}' ERR

log() {
  echo "[ops01-customization] $(date -Is) $*"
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
    log "postcustomization phase detected; configuring ops01."
    ;;
  *)
    log "Unknown phase '${PHASE}'; continuing as postcustomization."
    ;;
esac

# ---------------------------------------------------------------------
# Lab constants
# ---------------------------------------------------------------------

HOSTNAME_SHORT="ops01"
HOSTNAME_FQDN="ops01.lab.local"
LAB_DOMAIN="lab.local"

OPS_IP="10.10.30.10"
OPS_CIDR="10.10.30.10/24"
OPS_GATEWAY="10.10.30.1"
DNS_SERVERS="1.1.1.1,8.8.8.8"

FW01_OPS_IP="10.10.30.1"
K8S_CP1_IP="10.10.10.10"
DB01_IP="10.10.20.10"

K8S_API_PORT="6443"
APP_NODEPORT_HTTP="30080"
POSTGRES_PORT="5432"
NODE_EXPORTER_PORT="9100"

APP_URL="http://${K8S_CP1_IP}:${APP_NODEPORT_HTTP}"

OPS_USER="gili"

# ---------------------------------------------------------------------
# Helper functions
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

detect_ops_interface() {
  OPS_IF="$(ip -o -4 addr show | awk -v ip="${OPS_IP}" '$4 ~ "^" ip "/" { print $2; exit }' || true)"

  if [[ -n "${OPS_IF:-}" ]]; then
    return 0
  fi

  OPS_IF="$(all_vm_nics | head -n1 || true)"
  [[ -n "${OPS_IF:-}" ]]
}

write_netplan() {
  log "Writing /etc/netplan/99-ops01.yaml for ${OPS_IF}"

  mkdir -p /etc/netplan/ops01-backup

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    -exec cp -a {} /etc/netplan/ops01-backup/ \; || true

  find /etc/netplan -maxdepth 1 -type f \( -name '*.yaml' -o -name '*.yml' \) \
    ! -name '99-ops01.yaml' \
    -exec sh -c 'mv "$1" "$1.disabled-by-ops01"' _ {} \; || true

  cat > /etc/netplan/99-ops01.yaml <<EOF_NETPLAN
network:
  version: 2
  renderer: networkd
  ethernets:
    ${OPS_IF}:
      dhcp4: false
      addresses:
        - ${OPS_CIDR}
      routes:
        - to: default
          via: ${OPS_GATEWAY}
      nameservers:
        addresses: [${DNS_SERVERS}]
        search: [${LAB_DOMAIN}]
EOF_NETPLAN

  chmod 0600 /etc/netplan/99-ops01.yaml
}

apply_netplan() {
  log "Applying netplan"

  ip link set "${OPS_IF}" up || true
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
10.10.30.1    fw01-ops fw01-ops.lab.local
10.10.30.10   ops01 ops01.lab.local
10.10.10.10   k8s-cp1 k8s-cp1.lab.local
10.10.20.10   db01 db01.lab.local
# lab static hosts end
EOF_HOSTS
}

write_ops_config() {
  log "Writing /etc/ops01-lab.conf"

  cat > /etc/ops01-lab.conf <<EOF_CONF
SCRIPT_VERSION="${SCRIPT_VERSION}"

OPS_IF="${OPS_IF}"
OPS_IP="${OPS_IP}"
OPS_CIDR="${OPS_CIDR}"
OPS_GATEWAY="${OPS_GATEWAY}"

FW01_OPS_IP="${FW01_OPS_IP}"
K8S_CP1_IP="${K8S_CP1_IP}"
DB01_IP="${DB01_IP}"

K8S_API_PORT="${K8S_API_PORT}"
APP_NODEPORT_HTTP="${APP_NODEPORT_HTTP}"
POSTGRES_PORT="${POSTGRES_PORT}"
NODE_EXPORTER_PORT="${NODE_EXPORTER_PORT}"

APP_URL="${APP_URL}"
OPS_USER="${OPS_USER}"
EOF_CONF

  chmod 0600 /etc/ops01-lab.conf
}

write_bootstrap_script() {
  log "Writing /usr/local/sbin/ops01-bootstrap.sh"

  cat > /usr/local/sbin/ops01-bootstrap.sh <<'EOF_BOOTSTRAP'
#!/usr/bin/env bash
set -Eeuo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

LOG_FILE="/var/log/ops01-bootstrap.log"

mkdir -p "$(dirname "$LOG_FILE")"
touch "$LOG_FILE"
chmod 0640 "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'rc=$?; echo "[ERROR] $(date -Is) line=${LINENO} exit_code=${rc}"; exit ${rc}' ERR

log() {
  echo "[ops01-bootstrap] $(date -Is) $*"
}

source /etc/ops01-lab.conf

BOOTSTRAP_MARKER="/var/lib/ops01-bootstrap.done"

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

install_packages() {
  log "Installing base ops packages"

  apt_wait
  apt-get update -y
  apt_wait

  apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    wget \
    gnupg \
    dnsutils \
    git \
    iproute2 \
    jq \
    less \
    net-tools \
    netcat-openbsd \
    netplan.io \
    open-vm-tools \
    openssh-server \
    postgresql-client \
    prometheus-node-exporter \
    tcpdump \
    traceroute \
    unzip \
    vim-tiny \
    xdg-utils

  systemctl enable --now ssh || true
  systemctl enable --now open-vm-tools || true
  systemctl enable --now prometheus-node-exporter || true

  log "Installing lightweight GUI stack"

  apt_wait
  apt-get install -y --no-install-recommends \
    dbus-x11 \
    fonts-dejavu \
    fonts-liberation \
    lightdm \
    lightdm-gtk-greeter \
    openbox \
    obconf \
    pcmanfm \
    tint2 \
    x11-xserver-utils \
    xinit \
    xorg \
    lxterminal

  log "Installing browsers"

  # GUI browsers:
  #   - NetSurf GTK: very lightweight graphical browser.
  #   - Falkon: graphical Qt browser, heavier than NetSurf but more compatible.
  #   - links2: can run in graphical mode with links2 -g.
  #
  # Text browsers:
  #   - lynx
  #   - w3m
  #
  # Install browser packages one by one so the VM still finishes even if
  # a package is unavailable in the current Ubuntu repo mirror.

  for pkg in netsurf-gtk falkon links2 lynx w3m; do
    if apt-get install -y --no-install-recommends "$pkg"; then
      log "Installed browser package: ${pkg}"
    else
      log "WARNING: failed to install browser package: ${pkg}; continuing."
    fi
  done

  systemctl enable lightdm || true
}

install_kubectl() {
  log "Installing kubectl"

  if command -v kubectl >/dev/null 2>&1; then
    kubectl version --client=true || true
    return 0
  fi

  local version
  version="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"

  curl -fsSLo /tmp/kubectl "https://dl.k8s.io/release/${version}/bin/linux/amd64/kubectl"
  install -o root -g root -m 0755 /tmp/kubectl /usr/local/bin/kubectl
  rm -f /tmp/kubectl

  kubectl version --client=true || true
}

configure_light_gui() {
  log "Configuring lightweight Openbox GUI"

  mkdir -p /etc/lightdm/lightdm.conf.d

  if id "${OPS_USER}" >/dev/null 2>&1; then
    cat > /etc/lightdm/lightdm.conf.d/50-ops01-autologin.conf <<EOF_LIGHTDM
[Seat:*]
autologin-user=${OPS_USER}
autologin-user-timeout=0
user-session=openbox
EOF_LIGHTDM
  else
    log "WARNING: user ${OPS_USER} does not exist. Skipping LightDM autologin."
  fi

  if id "${OPS_USER}" >/dev/null 2>&1; then
    local home_dir
    home_dir="$(getent passwd "${OPS_USER}" | cut -d: -f6)"

    mkdir -p "${home_dir}/.config/openbox"
    mkdir -p "${home_dir}/Desktop"

    cat > "${home_dir}/.config/openbox/autostart" <<'EOF_AUTOSTART'
# Lightweight ops01 desktop startup.
tint2 &
lxterminal --geometry=120x32 &
EOF_AUTOSTART

    cat > /usr/local/bin/ops-open-url <<'EOF_OPENURL'
#!/usr/bin/env bash
set -euo pipefail

URL="${1:-http://10.10.10.10:30080/login}"

if command -v netsurf-gtk >/dev/null 2>&1; then
  exec netsurf-gtk "$URL"
elif command -v falkon >/dev/null 2>&1; then
  exec falkon "$URL"
elif command -v links2 >/dev/null 2>&1; then
  exec links2 -g "$URL"
else
  echo "No graphical browser found. Try lynx or w3m from terminal:"
  echo "  lynx $URL"
  exit 1
fi
EOF_OPENURL
    chmod 0755 /usr/local/bin/ops-open-url

    cat > "${home_dir}/Desktop/RBAC-Honeypot.desktop" <<EOF_DESKTOP
[Desktop Entry]
Type=Application
Name=RBAC Honeypot Login
Comment=Open honeypot login route
Exec=/usr/local/bin/ops-open-url ${APP_URL}/login
Terminal=false
Categories=Network;WebBrowser;
EOF_DESKTOP

    cat > "${home_dir}/Desktop/RBAC-Real-Login.desktop" <<EOF_DESKTOP
[Desktop Entry]
Type=Application
Name=RBAC Real Login
Comment=Open real application login route
Exec=/usr/local/bin/ops-open-url ${APP_URL}/loguser
Terminal=false
Categories=Network;WebBrowser;
EOF_DESKTOP

    cat > "${home_dir}/Desktop/RBAC-Admin.desktop" <<EOF_DESKTOP
[Desktop Entry]
Type=Application
Name=RBAC Admin
Comment=Open admin dashboard
Exec=/usr/local/bin/ops-open-url ${APP_URL}/admin
Terminal=false
Categories=Network;WebBrowser;
EOF_DESKTOP

    chmod +x "${home_dir}/Desktop/"*.desktop || true
    chown -R "${OPS_USER}:${OPS_USER}" "${home_dir}/.config" "${home_dir}/Desktop"
  fi

  systemctl set-default graphical.target || true
  systemctl restart lightdm || true
}

write_kubeconfig_helper() {
  log "Writing /usr/local/sbin/ops01-install-kubeconfig.sh"

  cat > /usr/local/sbin/ops01-install-kubeconfig.sh <<'EOF_KUBECONFIG'
#!/usr/bin/env bash
set -euo pipefail

# Usage:
#   sudo ops01-install-kubeconfig.sh /path/to/k3s.yaml
#
# First copy kubeconfig from k8s-cp1:
#   on k8s-cp1:
#     sudo cat /etc/rancher/k3s/k3s.yaml
#
# Save it on ops01, for example:
#   /tmp/k3s.yaml
#
# Then run:
#   sudo ops01-install-kubeconfig.sh /tmp/k3s.yaml

SRC="${1:-}"

if [[ -z "${SRC}" || ! -f "${SRC}" ]]; then
  echo "Usage: sudo ops01-install-kubeconfig.sh /path/to/k3s.yaml"
  exit 1
fi

K8S_API="https://10.10.10.10:6443"
OPS_USER="gili"

mkdir -p /root/.kube

sed -E "s#server: https://127.0.0.1:6443#server: ${K8S_API}#; s#server: https://localhost:6443#server: ${K8S_API}#" \
  "${SRC}" > /root/.kube/config

chmod 0600 /root/.kube/config

if id "${OPS_USER}" >/dev/null 2>&1; then
  HOME_DIR="$(getent passwd "${OPS_USER}" | cut -d: -f6)"
  mkdir -p "${HOME_DIR}/.kube"
  cp /root/.kube/config "${HOME_DIR}/.kube/config"
  chown -R "${OPS_USER}:${OPS_USER}" "${HOME_DIR}/.kube"
  chmod 0600 "${HOME_DIR}/.kube/config"
fi

echo "Installed kubeconfig for root"
if id "${OPS_USER}" >/dev/null 2>&1; then
  echo "Installed kubeconfig for ${OPS_USER}"
fi

kubectl get nodes -o wide || true
EOF_KUBECONFIG

  chmod 0755 /usr/local/sbin/ops01-install-kubeconfig.sh
}

write_summary() {
  log "Writing /root/ops01-summary.txt"

  cat > /root/ops01-summary.txt <<EOF_SUMMARY
ops01 summary generated at $(date -Is)

Version:
  ${SCRIPT_VERSION}

Network:
  interface: ${OPS_IF}
  ip:        ${OPS_CIDR}
  gateway:   ${OPS_GATEWAY}

Role:
  Lightweight GUI operations/browser-testing VM.

Main app URLs:
  Honeypot login: ${APP_URL}/login
  Real login:     ${APP_URL}/loguser
  Admin:          ${APP_URL}/admin
  Honeypot admin: ${APP_URL}/admin/honeypot
  Games:          ${APP_URL}/games
  Metrics:        ${APP_URL}/metrics

Expected lab targets:
  fw01 OPS:       ${FW01_OPS_IP}
  k8s-cp1 API:   ${K8S_CP1_IP}:${K8S_API_PORT}
  k8s-cp1 app:   ${K8S_CP1_IP}:${APP_NODEPORT_HTTP}
  db01 postgres: ${DB01_IP}:${POSTGRES_PORT}

Installed browser targets:
  GUI:  netsurf-gtk, falkon, links2 -g
  CLI:  lynx, w3m, links2

Kubeconfig:
  kubectl is installed.
  To configure kubectl, copy /etc/rancher/k3s/k3s.yaml from k8s-cp1
  and run:
    sudo ops01-install-kubeconfig.sh /tmp/k3s.yaml

Useful commands:
  sudo ops01-lab-check.sh
  ops-open-url ${APP_URL}/login
  ops-open-url ${APP_URL}/loguser
  lynx ${APP_URL}/login
  w3m ${APP_URL}/login
EOF_SUMMARY

  chmod 0600 /root/ops01-summary.txt
}

main() {
  if [[ -f "$BOOTSTRAP_MARKER" ]]; then
    log "Bootstrap marker exists; checking current state and exiting."
    systemctl is-active lightdm || true
    systemctl is-active prometheus-node-exporter || true
    exit 0
  fi

  log "Starting ops01 bootstrap"

  install_packages
  install_kubectl
  configure_light_gui
  write_kubeconfig_helper
  write_summary

  mkdir -p /var/lib
  touch "$BOOTSTRAP_MARKER"

  log "ops01 bootstrap completed successfully"
}

main "$@"
EOF_BOOTSTRAP

  chmod 0755 /usr/local/sbin/ops01-bootstrap.sh
}

write_bootstrap_service() {
  log "Writing ops01-bootstrap systemd service"

  cat > /etc/systemd/system/ops01-bootstrap.service <<'EOF_SERVICE'
[Unit]
Description=ops01 lightweight GUI and operations bootstrap
Wants=network-online.target
After=network-online.target
ConditionPathExists=/etc/ops01-lab.conf
StartLimitIntervalSec=1200
StartLimitBurst=5

[Service]
Type=oneshot
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/usr/local/sbin/ops01-bootstrap.sh
RemainAfterExit=yes
Restart=on-failure
RestartSec=60

[Install]
WantedBy=multi-user.target
EOF_SERVICE

  systemctl daemon-reload
  systemctl enable ops01-bootstrap.service
}

write_check_script() {
  log "Writing /usr/local/sbin/ops01-lab-check.sh"

  cat > /usr/local/sbin/ops01-lab-check.sh <<'EOF_CHECK'
#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

source /etc/ops01-lab.conf

echo "=== ops01 interfaces ==="
ip -br addr || true

echo
echo "=== routes ==="
ip route || true

echo
echo "=== memory and disk ==="
free -h || true
df -h / || true

echo
echo "=== services ==="
systemctl status ssh --no-pager || true
systemctl status open-vm-tools --no-pager || true
systemctl status prometheus-node-exporter --no-pager || true
systemctl status lightdm --no-pager || true
systemctl status ops01-bootstrap --no-pager || true

echo
echo "=== listening ports ==="
ss -lntp || true

echo
echo "=== browser commands ==="
for cmd in netsurf-gtk falkon links2 lynx w3m ops-open-url; do
  if command -v "$cmd" >/dev/null 2>&1; then
    echo "$cmd: $(command -v "$cmd")"
  else
    echo "$cmd: missing"
  fi
done

echo
echo "=== connectivity checks ==="
echo "fw01 OPS gateway: ${FW01_OPS_IP}"
nc -zv -w 5 "${FW01_OPS_IP}" 22 || true

echo
echo "k8s-cp1 app NodePort: ${K8S_CP1_IP}:${APP_NODEPORT_HTTP}"
nc -zv -w 5 "${K8S_CP1_IP}" "${APP_NODEPORT_HTTP}" || true

echo
echo "k8s-cp1 API: ${K8S_CP1_IP}:${K8S_API_PORT}"
nc -zv -w 5 "${K8S_CP1_IP}" "${K8S_API_PORT}" || true

echo
echo "db01 PostgreSQL: ${DB01_IP}:${POSTGRES_PORT}"
nc -zv -w 5 "${DB01_IP}" "${POSTGRES_PORT}" || true

echo
echo "=== app HTTP checks ==="
echo "--- healthz ---"
curl -fsS "${APP_URL}/healthz" || true
echo

echo "--- readyz ---"
curl -fsS "${APP_URL}/readyz" || true
echo

echo "--- honeypot login headers ---"
curl -Is "${APP_URL}/login" | head || true
echo

echo "--- real login headers ---"
curl -Is "${APP_URL}/loguser" | head || true
echo

echo "--- metrics sample ---"
curl -fsS "${APP_URL}/metrics" | head || true
echo

echo
echo "=== PostgreSQL login test ==="
PGPASSWORD='LabPass123' psql \
  "host=${DB01_IP} port=${POSTGRES_PORT} user=rbac_app dbname=rbac_lab sslmode=disable" \
  -c 'select * from lab_db_ready;' || true

echo
echo "=== kubectl check ==="
if [[ -f /root/.kube/config || -n "${KUBECONFIG:-}" ]]; then
  kubectl get nodes -o wide || true
  kubectl -n rbac-lab get all -o wide || true
else
  echo "No kubeconfig found yet."
  echo "Copy /etc/rancher/k3s/k3s.yaml from k8s-cp1 and run:"
  echo "  sudo ops01-install-kubeconfig.sh /tmp/k3s.yaml"
fi

echo
echo "=== node exporter check ==="
curl -s http://127.0.0.1:9100/metrics | head || true

echo
echo "=== summary ==="
sudo cat /root/ops01-summary.txt || true

echo
echo "=== recent customization log ==="
sudo tail -n 120 /var/log/ops01-guest-customization.log || true

echo
echo "=== recent bootstrap log ==="
sudo tail -n 220 /var/log/ops01-bootstrap.log || true
EOF_CHECK

  chmod 0755 /usr/local/sbin/ops01-lab-check.sh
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

log "Detecting OPS interface"

detect_ops_interface || {
  log "ERROR: could not detect OPS interface"
  exit 1
}

log "Detected OPS interface: ${OPS_IF}"

write_netplan
apply_netplan
write_hosts_entries
write_ops_config
write_bootstrap_script
write_bootstrap_service
write_check_script

cat > /etc/motd <<'EOF_MOTD'
ops01 - lightweight GUI operations/browser VM for the vSphere lab

Useful commands:
  sudo ops01-lab-check.sh
  sudo journalctl -u ops01-bootstrap -f
  ops-open-url http://10.10.10.10:30080/login
  ops-open-url http://10.10.10.10:30080/loguser
  lynx http://10.10.10.10:30080/login
  w3m http://10.10.10.10:30080/login
  sudo cat /root/ops01-summary.txt
EOF_MOTD

log "Starting ops01 bootstrap service in background"
systemctl start ops01-bootstrap.service --no-block || true

log "ops01 guest customization finished successfully. Bootstrap continues in the background."
exit 0
