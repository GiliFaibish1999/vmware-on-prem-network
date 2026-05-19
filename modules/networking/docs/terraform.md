# Terraform vSphere Networking Module

This Terraform module provisions the base **vSphere standard networking layer** for an existing ESXi host inside an existing vSphere datacenter.  
It creates **standard virtual switches**, creates **standard port groups** on those switches, and then resolves each created port group into a VM-usable `vsphere_network` ID.

> Build the networking foundation vSphere : define host-level standard switches, attach physical/virtual uplinks, create VLAN-aware port groups, and expose those port groups as network IDs for later VM's.


![](diagram-net.png)

## Documentation Sections
1) [Usage](#usage)
2) [Variables](#variables)
3) [Resources](#resources)
4) [Inputs](#inputs)
5) [Outputs](#outputs)
6) [Requirements](#requirements)

## Usage

```hcl
module "networking" {
  source        = "./modules/networking"
  datacenter_id = local.datacenter_moid
  host_ids = {
    main = local.esxi_host_id
  }
  switches_configmap    = var.switches_configmap
  port_groups_configmap = var.port_groups_configmap

  depends_on = [
    module.datacenter
  ]
}

```

<br />

## Variables

### 1. `datacenter_id`

The vSphere datacenter ID/MOID used to resolve created port groups as VM-usable vSphere networks.

```hcl
variable "datacenter_id" {
  description = "vSphere datacenter ID/MOID used to resolve created port groups as networks."
  type        = string
}
```

**example:**

```hcl
datacenter_id = module.datacenter.datacenter_id
```
---

### 2. `host_ids`

Map of logical host keys to vSphere host system IDs.

```hcl
variable "host_ids" {
  description = "Map of logical host keys to vSphere host system IDs."
  type        = map(string)
}
```

**example:**

```hcl
host_ids = {
  esxi = module.datacenter.esxi_host_id
}
```

---

### 3. `switches_configmap`

Configuration map for vSphere standard virtual switches.

```hcl
variable "switches_configmap" {
  description = "A map that defines the configuration for each port group. Each group is represented by an object."
  type = map(object({
    name             = string
    host_key         = string
    network_adapters = list(string)
    active_nics      = list(string)
    standby_nics     = list(string)
  }))
}
```

**example:**

```hcl
switches_configmap = {
  lab_switch = {
    name             = "vSwitch-lab"
    host_key         = "esxi"
    network_adapters = []
    active_nics      = []
    standby_nics     = []
  }
}
```

**fields:**

| Field | Description |
|------|-------------|
| `name` | Name of the standard virtual switch to create on the ESXi host. |
| `host_key` | Logical key used to select the ESXi host from `host_ids`. |
| `network_adapters` | List of physical NICs/uplinks assigned to the switch. Can be empty for an internal-only switch. |
| `active_nics` | List of active NICs for switch teaming. |
| `standby_nics` | List of standby NICs for switch teaming. |

> **Note** - `active_nics`, and `standby_nics` can be empty lists.

---

### 4. `port_groups_configmap`

Configuration map for vSphere standard port groups.

```hcl
variable "port_groups_configmap" {
  description = "A map that defines the configuration for each port group. Each group is represented by an object."
  type = map(object({
    name              = string
    host_key          = string
    switch_key        = string
    vlan_id           = optional(number)
    allow_promiscuous = optional(bool)
  }))
}
```

**example:**

```hcl
port_groups_configmap = {
  k8s_net = {
    name              = "K8S-NET"
    host_key          = "esxi"
    switch_key        = "lab_switch"
    vlan_id           = 10
    allow_promiscuous = false
  }

  data_net = {
    name              = "DATA-NET"
    host_key          = "esxi"
    switch_key        = "lab_switch"
    vlan_id           = 20
    allow_promiscuous = false
  }

  ops_net = {
    name              = "OPS-NET"
    host_key          = "esxi"
    switch_key        = "lab_switch"
    vlan_id           = 30
    allow_promiscuous = false
  }
}
```

**fields:**

| Field | Description |
|------|-------------|
| `name` | Name of the port group to create. |
| `host_key` | Logical key used to select the ESXi host from `host_ids`. |
| `switch_key` | Logical key used to select the virtual switch from `switches_configmap`. |
| `vlan_id` | Optional VLAN ID assigned to the port group. |
| `allow_promiscuous` | Optional security setting for promiscuous mode on the port group. |

> **Note** -
> The `switch_key` must match one of the keys in `switches_configmap`.  
> This is how the module knows on which virtual switch each port group should be created.

<br /> <br />

## Resources

| Name | Type |
|------|------|
| [vsphere_host_virtual_switch.sw](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/host_virtual_switch) | resource |
| [vsphere_host_port_group.pg](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/host_port_group) | resource |
| [data.vsphere_network.pg_network](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/data-sources/network) | data source |

<br />

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_datacenter_id"></a> [datacenter_id](#input_datacenter_id) | vSphere datacenter ID/MOID used to resolve created port groups as networks. | `string` | n/a | yes |
| <a name="input_host_ids"></a> [host_ids](#input_host_ids) | Map of logical host keys to vSphere host system IDs. | `map(string)` | n/a | yes |
| <a name="input_switches_configmap"></a> [switches_configmap](#input_switches_configmap) | Map defining the standard virtual switches to create on ESXi hosts. | `map(object({ name = string host_key = string network_adapters = list(string) active_nics = list(string) standby_nics = list(string) }))` | n/a | yes |
| <a name="input_port_groups_configmap"></a> [port_groups_configmap](#input_port_groups_configmap) | Map defining the standard port groups to create on the configured virtual switches. | `map(object({ name = string host_key = string switch_key = string vlan_id = optional(number) allow_promiscuous = optional(bool) }))` | n/a | yes |

<br />

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_groups_details"></a> [groups_details](#output_groups_details) | Details for the created port groups, including port group ID, name, resolved VM network ID, computed policy, key, and ports. |
| <a name="output_switches_details"></a> [switches_details](#output_switches_details) | Details for the created standard virtual switches, including switch ID, MTU, and number of ports. |


<br />

## Requirements

| Name | Version |
|------|---------|
| Terraform | `>= 1.3` |
| vSphere provider | `>= 2.15.2` |


