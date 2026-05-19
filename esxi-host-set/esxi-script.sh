
####################
# PART 1 — NETWORK #
####################

# Verify 
esxcli network nic list
# you see something like vmnic0   Up   ...
# if not do this : pull out Ethernet cable from adapter → Wait 2–3 seconds  → Plug it back firmly

# Create vSwitch0 
esxcli network vswitch standard add -v vSwitch0

# Attach uplink 
esxcli network vswitch standard uplink add -v vSwitch0 -u vusb0

# Create port groups 
esxcli network vswitch standard portgroup add -p "Management Network" -v vSwitch0
esxcli network vswitch standard portgroup add -p "VM Network" -v vSwitch0

# Create VMkernel (management interface) 
esxcli network ip interface add -i vmk0 -p "Management Network"

# Assign IP 
esxcli network ip interface ipv4 set -i vmk0 -t dhcp
esxcli network ip interface set -i vmk0 -e true
esxcli network ip interface ipv4 get

# Assign static IP 
esxcli network ip interface ipv4 set \
  --interface-name=vmk0 \
  --type=static \
  --ipv4=192.168.1.126 \
  --netmask=255.255.255.0 \
  --gateway=192.168.1.1

# Verify 
esxcli network ip interface list
esxcli network vswitch standard list

##########################
# PART 2 — DNS + ROUTING #
##########################

# Set DNS and hostname 
esxcli network ip dns server add --server=192.168.1.1
esxcli system hostname set --fqdn=esxi.local

####################
# PART 3 — STORAGE #
####################

esxcli storage core device list | grep -E "Display Name|Size|Is USB"
# you should see something like mpx.vmhba33:C0:T0:L0 

partedUtil getptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0

# Create partition (VMFS)
partedUtil setptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0 \
    gpt "1 2048 1953525134 AA31E02A400F11DB9590000C2911D1B8 0"
partedUtil getptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0

# Create datastore
vmkfstools -C vmfs6 -S datastore1 \
  /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0:1

esxcli storage core adapter rescan --all
esxcli storage filesystem list
# you should see something like datastore1   VMFS6   mounted

#################
# PART 4 — TIME #
#################
esxcli system ntp set \
  --server=0.pool.ntp.org \
  --server=1.pool.ntp.org \
  --server=2.pool.ntp.org

esxcli system ntp set --enabled=true
/etc/init.d/ntpd restart

ntpq -p
date


####################
# PART 5 — LICENSE #
####################
vim-cmd vimsvc/license --set YOUR_REAL_LICENSE_KEY
vim-cmd vimsvc/license --show
/etc/init.d/hostd restart
/etc/init.d/vpxa restart

esxcli network ip interface list
esxcli network vswitch standard list
esxcli storage filesystem list
vim-cmd vimsvc/license --show
