# download ova from "https://cloud-images.ubuntu.com/jammy/20260320/jammy-server-cloudimg-amd64.ova"
# in esxi host client, create a vm from this ova file
cat > user-data <<'EOF'
#cloud-config
hostname: jammy-vm
manage_etc_hosts: true

users:
  - default
  - name: gili
    gecos: Gili Admin
    groups: [adm, sudo]
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: false
    plain_text_passwd: 'LabPass=123'

ssh_pwauth: true
disable_root: true

runcmd:
  - systemctl enable --now open-vm-tools || true
  - systemctl enable --now ssh || true
  - mkdir -p /etc/vmware-tools
  - |
    cat >/etc/vmware-tools/tools.conf <<'TOOLS'
    [deployPkg]
    enable-custom-scripts = true
    TOOLS
  - systemctl restart open-vm-tools || true
EOF

cat > meta-data <<'EOF'
instance-id: jammy-vm-003
local-hostname: jammy-vm
EOF


base64 -i user-data | tr -d '\n' > userdata.b64
base64 -i meta-data | tr -d '\n' > metadata.b64

# in esxi host client, go to edit settings, advanced, and add
# Path : jammy-vm → Edit → VM Options → Advanced → Configuration Parameters

# guestinfo.metadata.encoding = base64
# guestinfo.metadata          = <content of metadata.b64>
# guestinfo.userdata.encoding = base64
# guestinfo.userdata          = <content of userdata.b64>

