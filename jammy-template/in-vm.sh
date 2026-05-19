# log into the vm with the username and password, and run 
cloud-init status --long
id gili
sudo whoami # expected 'root'

# Check SSH and VMware Tools:
systemctl status ssh --no-pager
systemctl status open-vm-tools --no-pager
vmware-toolbox-cmd -v

# Enable VMware guest customization scripts
sudo mkdir -p /etc/vmware-tools

sudo tee /etc/vmware-tools/tools.conf >/dev/null <<'EOF'
[deployPkg]
enable-custom-scripts = true
EOF

sudo systemctl restart open-vm-tools

#verify
sudo vmware-toolbox-cmd config get deployPkg enable-custom-scripts # expected 'true'

# Install/verify the minimum packages
sudo apt update
sudo apt install -y open-vm-tools openssh-server perl cloud-init
sudo systemctl enable --now open-vm-tools
sudo systemctl enable --now ssh

# Then clean cloud-init and machine identity
sudo cloud-init clean --logs
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id
sudo ln -sf /etc/machine-id /var/lib/dbus/machine-id

# Do not reboot after this. Shut down:
sudo shutdown -h now

# temporary GuestInfo parameters should diappear, 
# if not - remove them
# guestinfo.metadata.encoding
# guestinfo.metadata
# guestinfo.userdata.encoding
# guestinfo.userdata