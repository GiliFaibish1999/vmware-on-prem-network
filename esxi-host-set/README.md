# ESXi Host Setting

<br />
<img src="./esxi_flow.gif" /> <br />

---

## 1. Target result

After completing this setup, the ESXi host should be reachable from the home LAN at:

```text
https://192.168.x.xxx/
```

The host should have this minimal network layout:

```text
Home LAN / Router
    |
    | uplink: vusb0
    |
ESXi Host: 192.168.x.xxx
    |
    └── vSwitch0
        ├── Management Network
        │   └── vmk0 / ESXi management IP: 192.168.x.xxx
        |
        └── VM Network
            └── used later for VCSA VM deployment
```

The resulting ESXi host values used in this lab were:

| Item | Value |
|---|---|
| ESXi host IP | `192.168.x.xxx` |
| Netmask | `255.255.255.0` |
| Gateway | `192.168.z.z` |
| DNS server | `192.168.z.z` |
| ESXi hostname/FQDN | `esxi.local` |
| Main vSwitch | `vSwitch0` |
| Management port group | `Management Network` |
| VM port group | `VM Network` |
| VMkernel interface | `vmk0` |
| Uplink used in this setup | `vusb0` |
| Datastore name | `datastore1` |
| Filesystem | `VMFS6` |

---

## 2. Scope

This README covers only the ESXi host bootstrap process:

1. Prepare ESXi installation USB.
2. Boot the Intel machine from USB.
3. Install ESXi on the SSD.
4. Enable ESXi Shell.
5. Configure `vSwitch0`.
6. Create `Management Network` and `VM Network`.
7. Configure `vmk0` with static management IP `192.168.x.xxx`.
8. Configure DNS and hostname.
9. Create the local VMFS datastore.
10. Configure NTP.
11. Validate access to the ESXi Host Client.
---
# Physical Architecture
<br />
<img src="./physic.png" /> <br />

---

## 3. Hardware and software used

### Hardware

The host was installed on an Intel-based machine with SSD storage.

### Software/tools

- VMware vSphere Hypervisor / ESXi ISO
- Rufus on Windows for creating the ESXi boot USB
- macOS `diskutil` only when the USB needed to be cleaned/reformatted
- ESXi Shell for post-install networking and storage commands

---

## 4. Prepare the ESXi installation USB

### Create the USB with Rufus on Windows

1. Open Rufus.
2. Insert the USB drive.
3. Select the ESXi ISO.
4. Use the following options:

```text
Boot selection  -> ESXi ISO
Partition scheme -> MBR
Target system   -> BIOS or UEFI
Write mode      -> ISO mode
```

The important point is to write the ESXi ISO in **ISO mode**.

### Clean the USB on macOS before recreating it

Use this only if the USB was previously used and needs to be cleaned before recreating the installer.

List disks:

```bash
diskutil list
```

Find the external physical USB disk, for example:

```text
/dev/disk18 (external, physical)
```

Erase it:

```bash
diskutil eraseDisk MS-DOS ESXIUSB MBRFormat /dev/disk18
```

If needed, unmount it:

```bash
diskutil unmountDisk /dev/disk18
```

> Replace `/dev/disk18` with the actual external disk identifier. Do not run this command against an internal disk.

---

## 5. Physical setup

Connect the machine before booting the installer:

1. Connect the SSD to the machine.
2. Connect the USB installer to the machine.
3. Connect the Ethernet/network adapter to the machine.
4. Power on or restart the machine.
5. Enter the boot menu.
6. Select the USB installer.

---
# Logical Architecture
<br />
<img src="./host-set.png"/> <br />

---

## 6. Install ESXi on the SSD

During the ESXi installer flow:

1. Continue through the ESXi installer.
2. On **Select a Disk to Install**, choose the SSD.
3. Set the root password when prompted.
4. Complete installation.
5. Reboot after installation.

After first boot, the ESXi Direct Console User Interface may show something like:

```text
To manage this host, go to: https://0.0.0.0/ (STATIC)
```

This is not the final state. The management network still needs to be configured manually.

---

## 7. Enable ESXi Shell

From the ESXi console:

1. Press `F2`.
2. Log in as `root`.
3. Go to:

```text
Troubleshooting Options -> ESXi Shell -> Enable
```

Then switch to the ESXi shell:

```text
Alt + F1
```

Log in:

```text
login: root
password: <your ESXi root password>
```

---

## 8. Verify network adapter detection

Run:

```bash
esxcli network nic list
```

Expected result: one network adapter should be shown as `Up`.

In the working setup, the uplink used later was:

```text
vusb0
```

If the adapter does not appear as up:

1. Pull out the Ethernet cable from the adapter.
2. Wait 2–3 seconds.
3. Plug it back firmly.
4. Restart networking services if needed:

```bash
/etc/init.d/networking restart
/etc/init.d/hostd restart
/etc/init.d/vpxa restart
/etc/init.d/nicmgmtd restart
```

Recheck:

```bash
esxcli network nic list
```

---

## 9. Configure `vSwitch0`

Create the standard switch:

```bash
esxcli network vswitch standard add -v vSwitch0
```

Attach the uplink:

```bash
esxcli network vswitch standard uplink add -v vSwitch0 -u vusb0
```

Create the management port group:

```bash
esxcli network vswitch standard portgroup add \
  -p "Management Network" \
  -v vSwitch0
```

Create the VM port group:

```bash
esxcli network vswitch standard portgroup add \
  -p "VM Network" \
  -v vSwitch0
```

At this point the host has the two required base port groups:

```text
vSwitch0
├── Management Network
└── VM Network
```

---

## 10. Create the ESXi management VMkernel interface

Create `vmk0` on `Management Network`:

```bash
esxcli network ip interface add \
  -i vmk0 \
  -p "Management Network"
```

Temporarily enable DHCP to verify that the interface works:

```bash
esxcli network ip interface ipv4 set -i vmk0 -t dhcp
esxcli network ip interface set -i vmk0 -e true
esxcli network ip interface ipv4 get
```

You should see `vmk0` receive an address from the home LAN.

---

## 11. Set the final static ESXi management IP

Set the final static IP:

```bash
esxcli network ip interface ipv4 set \
  --interface-name=vmk0 \
  --type=static \
  --ipv4=192.168.x.xxx \
  --netmask=255.255.255.0 \
  --gateway=192.168.z.z
```

Verify:

```bash
esxcli network ip interface list
esxcli network ip interface ipv4 get
esxcli network vswitch standard list
```

Expected management endpoint:

```text
https://192.168.x.xxx/
```

---

## 12. Configure DNS and hostname

Set the DNS server to the home router:

```bash
esxcli network ip dns server add --server=192.168.z.z
```

Set the ESXi hostname/FQDN:

```bash
esxcli system hostname set --fqdn=esxi.local
```

Verify hostname:

```bash
esxcli system hostname get
```

---

## 13. Create the VMFS datastore

First, identify the target disk:

```bash
esxcli storage core device list | grep -E "Display Name|Size|Is USB|Status"
```

In the working notes, the disk appeared as:

```text
mpx.vmhba33:C0:T0:L0
```

Check the existing partition table:

```bash
partedUtil getptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0
```

Create a GPT partition for VMFS:

```bash
partedUtil setptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0 \
  gpt "1 2048 1953525134 AA31E02A400F11DB9590000C2911D1B8 0"
```

Check the partition table again:

```bash
partedUtil getptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0
```

Create the VMFS6 datastore:

```bash
vmkfstools -C vmfs6 -S datastore1 \
  /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0:1
```

Rescan storage:

```bash
esxcli storage core adapter rescan --all
```

Verify datastore mount:

```bash
esxcli storage filesystem list
```

Expected result:

```text
datastore1   VMFS6   mounted
```

> The disk path can change between machines or installs. Always verify the disk identifier before running `partedUtil` or `vmkfstools`.

---

## 14. Configure NTP

Set NTP servers:

```bash
esxcli system ntp set \
  --server=0.pool.ntp.org \
  --server=1.pool.ntp.org \
  --server=2.pool.ntp.org
```

Enable NTP:

```bash
esxcli system ntp set --enabled=true
```

Restart NTP:

```bash
/etc/init.d/ntpd restart
```

Verify:

```bash
ntpq -p
date
```

---

## 15. Final validation checklist

Run these checks from the ESXi shell.

### Network adapters

```bash
esxcli network nic list
```

Expected:

```text
vusb0   Up
```

### VMkernel management IP

```bash
esxcli network ip interface ipv4 get
```

Expected:

```text
vmk0   192.168.x.xxx   STATIC
```

### vSwitch and port groups

```bash
esxcli network vswitch standard list
```

Expected structure:

```text
vSwitch0
  Uplink: vusb0
  Port groups:
    Management Network
    VM Network
```

### DNS and hostname

```bash
esxcli network ip dns server list
esxcli system hostname get
```

Expected:

```text
DNS: 192.168.z.z
FQDN: esxi.local
```

### Storage

```bash
esxcli storage filesystem list
```

Expected:

```text
datastore1   VMFS6   mounted
```

### Time

```bash
ntpq -p
date
```

Expected:

```text
NTP is running and time is correct.
```

---

## 16. Access the ESXi Host Client

From a browser on the same LAN:

```text
https://192.168.x.xxx/
```

Log in with:

```text
User: root
Password: <ESXi root password>
```

After login, confirm that the host shows:

- `vSwitch0`
- `Management Network`
- `VM Network`
- `datastore1`
- ESXi management IP `192.168.x.xxx`

---

## 17. Why this setup was required before vCenter

This ESXi bootstrap created the minimum stable base needed for the next step: deploying vCenter Server Appliance as a VM on the host.

The important point is that vCenter was not installed directly on the laptop/host OS. It was later deployed as a VCSA VM onto this prepared ESXi host.

For that to work, the ESXi host first needed:

1. A reachable management IP: `192.168.x.xxx`.
2. A working management VMkernel interface: `vmk0`.
3. A connected uplink to the home LAN: `vusb0`.
4. A standard switch: `vSwitch0`.
5. A management port group: `Management Network`.
6. A VM port group for appliance deployment: `VM Network`.
7. A datastore where the VCSA VM could be placed: `datastore1`.
8. Working DNS, gateway, and time configuration.

Only after this stage was complete did it make sense to deploy VCSA and later continue toward the vSphere-managed lab.

---

## 18. Command-only version

For convenience, this is the compact command sequence from the final working setup.

```bash
################################
# 1. Verify network adapter
################################

esxcli network nic list

/etc/init.d/networking restart
/etc/init.d/hostd restart
/etc/init.d/vpxa restart
/etc/init.d/nicmgmtd restart

################################
# 2. Create vSwitch0 and port groups
################################

esxcli network vswitch standard add -v vSwitch0
esxcli network vswitch standard uplink add -v vSwitch0 -u vusb0

esxcli network vswitch standard portgroup add \
  -p "Management Network" \
  -v vSwitch0

esxcli network vswitch standard portgroup add \
  -p "VM Network" \
  -v vSwitch0

################################
# 3. Create and configure vmk0
################################

esxcli network ip interface add \
  -i vmk0 \
  -p "Management Network"

esxcli network ip interface ipv4 set -i vmk0 -t dhcp
esxcli network ip interface set -i vmk0 -e true
esxcli network ip interface ipv4 get

esxcli network ip interface ipv4 set \
  --interface-name=vmk0 \
  --type=static \
  --ipv4=192.168.x.xxx \
  --netmask=255.255.255.0 \
  --gateway=192.168.z.z

################################
# 4. DNS and hostname
################################

esxcli network ip dns server add --server=192.168.z.z
esxcli system hostname set --fqdn=esxi.local

################################
# 5. Datastore
################################

esxcli storage core device list | grep -E "Display Name|Size|Is USB|Status"
partedUtil getptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0

partedUtil setptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0 \
  gpt "1 2048 1953525134 AA31E02A400F11DB9590000C2911D1B8 0"

partedUtil getptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0

vmkfstools -C vmfs6 -S datastore1 \
  /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0:1

esxcli storage core adapter rescan --all
esxcli storage filesystem list

################################
# 6. NTP
################################

esxcli system ntp set \
  --server=0.pool.ntp.org \
  --server=1.pool.ntp.org \
  --server=2.pool.ntp.org

esxcli system ntp set --enabled=true
/etc/init.d/ntpd restart

ntpq -p
date

################################
# 7. Final verification
################################

esxcli network nic list
esxcli network ip interface list
esxcli network ip interface ipv4 get
esxcli network vswitch standard list
esxcli storage filesystem list
```

---

## 19. Troubleshooting notes

### ESXi shows `https://0.0.0.0/`

This means the management network is not properly configured yet. Continue with the `vSwitch0`, `Management Network`, `vmk0`, and static IP configuration.

### Network adapter is not up

Run:

```bash
esxcli network nic list
```

If the adapter is down or not detected:

1. Re-seat the Ethernet cable.
2. Re-seat the USB/network adapter.
3. Restart services:

```bash
/etc/init.d/networking restart
/etc/init.d/hostd restart
/etc/init.d/vpxa restart
/etc/init.d/nicmgmtd restart
```

### Cannot open `https://192.168.x.xxx/`

Check:

```bash
esxcli network ip interface ipv4 get
esxcli network vswitch standard list
esxcli network nic list
```

Confirm:

- `vmk0` has `192.168.x.xxx`.
- `vSwitch0` exists.
- `Management Network` exists.
- `vusb0` is attached as uplink.
- The workstation browser is on the same home LAN.

### Datastore does not appear

Run:

```bash
esxcli storage core adapter rescan --all
esxcli storage filesystem list
```

If it still does not appear, recheck the disk identifier and partition table:

```bash
esxcli storage core device list | grep -E "Display Name|Size|Is USB|Status"
partedUtil getptbl /vmfs/devices/disks/mpx.vmhba33:C0:T0:L0
```
---