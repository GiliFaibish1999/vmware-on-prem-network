# VCSA on ESXi Bootstrap — Pre-Terraform Setup

This document describes only the initial vCenter Server Appliance deployment that was done **before** any Terraform-created lab networking or lab VMs existed.

At this point, the ESXi host had only the original ESXi networks:

```text
vSwitch0
├── Management Network   # ESXi management / vmkernel network
└── VM Network           # Regular VM port group used to deploy the VCSA VM
```

The goal of this step was to deploy a working **vCenter Server Appliance (VCSA)** directly on the existing ESXi host and make it usable as the vSphere management endpoint.

---

## Final result of this step

```text
ESXi host:          192.168.1.126
VCSA / vCenter IP:  192.168.1.239
vCenter DNS name:   myvc83.local
vCenter URL:        https://myvc83.local/ui
VCSA management:    https://myvc83.local:5480
Deployment network: VM Network
```

The vCenter appliance was a VM deployed on the ESXi host. It was not part of the later Terraform lab network design.

---

## Scope
This document covers:

1. Preparing DNS in the router before the VCSA deployment.
2. Deploying VCSA as a VM on the existing ESXi host.
3. Using the existing `VM Network` port group.
4. Accessing the vSphere Client after the deployment.


---

## Starting point

The ESXi host was already installed and reachable from the home LAN.

```text
ESXi host IP: 192.168.x.xxx
ESXi login:   root
```

ESXi port groups :

| ESXi network | Purpose in this step |
|---|---|
| `Management Network` | ESXi host management network |
| `VM Network` | Port group used by the new VCSA VM |

---

## Step 1 — Prepare router DNS first

Before deploying the appliance, create a local DNS entry was in the router.<br />
**for example:**

```text
myvc83.local -> 192.168.1.239
```

The router therefore becomes the DNS server that knows how to resolve the future vCenter name before the VCSA VM exists.<br />
This makes the future vCenter name resolvable on the home LAN in advance.

---

## Step 2 — Deploy the VCSA VM on the host
Download the vcsa volume, and start a VM on the host from the provided OVF file. 
The VCSA installer creates the appliance VM on the ESXi host.

key deployment values:

```yml
Target host:         192.168.*.*** #host url
Deployment network:  VM Network
VCSA VM name:        myvc83
Disk mode:           thin
Deployment size:     tiny
```
### Process Parts:
```yml
Stage 1: Deploy the appliance VM onto ESXi
Stage 2: Configure vCenter services
```
---

## Step 3 - Set Vcenter
start vcenter and set your values.
| VCSA JSON path | Meaning | Value used |
|---|---|---|
| `new_vcsa.esxi.hostname` | Existing ESXi host to deploy onto | `192.168.x.xxx` |
| `new_vcsa.esxi.username` | ESXi login user | `root` |
| `new_vcsa.esxi.deployment_network` | ESXi port group for the VCSA VM | `VM Network` |
| `new_vcsa.esxi.datastore` | Datastore where the VCSA VM is stored | `<ESXI_DATASTORE_USED_FOR_VCSA>` |
| `new_vcsa.appliance.name` | VM name shown in ESXi inventory | `myvc83` |
| `new_vcsa.appliance.deployment_option` | VCSA size | `tiny` |
| `new_vcsa.appliance.thin_disk_mode` | Thin-provisioned VCSA disks | `true` |
| `new_vcsa.network.mode` | Static or DHCP | `static` |
| `new_vcsa.network.system_name` | VCSA system name / PNID field | `192.168.1.239` |
| `new_vcsa.network.ip` | Static IP of the VCSA VM | `192.168.1.239` |
| `new_vcsa.network.prefix` | IPv4 prefix | `24` |
| `new_vcsa.network.gateway` | Home LAN gateway | `<HOME_ROUTER_GATEWAY_IP>` |
| `new_vcsa.network.dns_servers` | DNS server that resolves `myvc83.local` | `<ROUTER_DNS_IP_THAT_RESOLVES_MYVC83_LOCAL>` |
| `new_vcsa.sso.domain_name` | vSphere SSO domain | `vsphere.local` |


### Important trick :

During VCSA deployment, the installer field represented in JSON as:

```json
"system_name": "192.168.1.239"
```

was set to the IP address itself.

#### **Reason:** 
even though router DNS was prepared for `myvc83.local`, the VCSA installer's **system name / PNID field** should be set to:

```text
192.168.1.239
```

The same IP is also used as the static appliance IP:

```json
"ip": "192.168.1.239"
```

So the core identity/network relationship is:

```text
Router DNS alias:      myvc83.local -> 192.168.1.239
VCSA system_name:      192.168.1.239
VCSA static IP:        192.168.1.239
Browser access name:   myvc83.local
```

This avoids relying on the FQDN during the VCSA installer validation, while still allowing normal browser access through the router DNS name after deployment.
#### Static networking
static IPv4 configuration:
```yml
IP family:    ipv4
Mode:         static
System name:  192.168.1.239
IP address:   192.168.1.239
Prefix:       24
Gateway:      <HOME_ROUTER_GATEWAY_IP>
DNS server:   <ROUTER_DNS_IP_THAT_RESOLVES_MYVC83_LOCAL>
```

The critical part is the duplicated IP value:

```text
system_name = 192.168.1.239
ip          = 192.168.1.239
```

The friendly name `myvc83.local` is provided by router DNS, not by setting the VCSA `system_name` to `myvc83.local`.

---
## Step 4 — Configure VCSA OS and SSO

The VCSA OS root password is used for appliance management:

```text
https://myvc83.local:5480
```

The SSO domain is used for vSphere Client login:

```text
SSO domain: vsphere.local
Login user: administrator@vsphere.local
```

Important distinction:

```text
myvc83.local   = router DNS name used to reach the vCenter appliance
vsphere.local  = vSphere SSO authentication domain
```

---
## Step 5 — Complete deployment and open vCenter

After all above is complete, open:

```text
https://myvc83.local/
```

Use the SSO administrator login:

```text
administrator@vsphere.local
```

---

## Validation checklist

From a workstation on the same LAN:

```bash
nslookup myvc83.local
```

Expected result:

```text
myvc83.local resolves to 192.168.1.239
```

Then test browser access:

```text
https://myvc83.local/
```

Also confirm that the appliance VM is connected to:

```text
VM Network
```

---

## Architecture
<br />
<img src="./diagram.png" alt="diagram" /> <br />

---

## Files

- `README.md` - this explanation.
- `vcsa_on_esxi.json` - VCSA installer definition file for this.
- `diagram.png` - Architecture diagram.