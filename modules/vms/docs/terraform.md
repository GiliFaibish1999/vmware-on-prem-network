# Terraform vSphere VMs Module

This Terraform module provisions and configures **Linux virtual machines** in a vSphere environment.  
It resolves the target **datastore**, resolves a base **vSphere network**, reads existing **VM templates**, optionally creates **Guest OS Customization Specifications**, and then deploys one or more VMs using a flexible map-based configuration.

> Build the workload layer of your vSphere : clone Linux VMs from templates, attach them to existing networks, place them in folders/resource pools/datastores, customize guest OS settings, assign tags, and expose VM IDs, names, IPs, datastore IDs, network IDs, template details, and customization spec IDs for downstream modules.

![](diagram-vm.png)

## Documentation Sections
1) [Usage](#usage)
2) [Variables](#variables)
3) [Resources](#resources)
4) [Inputs](#inputs)
5) [Outputs](#outputs)
6) [Requirements](#requirements)

## Usage

```hcl
module "vms" {
  source = "./modules/vms"

  default_resource_pool_id = local.resource_pool_id
  default_ds_name          = var.ds_name
  vm_network_name          = var.vm_network_name
  datacenter_moid          = local.datacenter_moid

  templates = var.templates

  guest_os_customizations = var.guest_os_customizations

  vms = local.vms_rendered

  depends_on = [
    module.datacenter,
    module.networking
  ]
}
```

<br />

## Variables

### 1. `default_resource_pool_id`

Default vSphere resource pool ID used for VMs when a VM-specific `resource_pool_id` is not provided.

```hcl
variable "default_resource_pool_id" {
  description = "Default resource pool for VMs."
  type        = string
}
```

**example:**

```hcl
default_resource_pool_id = module.datacenter.resource_pool_id
```

---

### 2. `default_ds_name`

Default datastore name used to resolve the datastore for VMs.

```hcl
variable "default_ds_name" {
  description = "Default datastore name for VMs."
  type        = string
}
```

**example:**

```hcl
default_ds_name = "datastore1"
```

> [!IMPORTANT]
> This module resolves the datastore by name using `data.vsphere_datastore.datastore`.  
> A VM can override this by setting `datastore_id` inside the relevant VM object.

---

### 3. `datacenter_moid`

vSphere datacenter MOID used to resolve datastores, networks, and VM templates.

```hcl
variable "datacenter_moid" {
  description = "datacenter moid."
  type        = string
}
```

**example:**

```hcl
datacenter_moid = module.datacenter.datacenter_moid
```

---

### 4. `vm_network_name`

Base vSphere network name resolved by the module.

```hcl
variable "vm_network_name" {
  description = "base network name."
  type        = string
}
```

**example:**

```hcl
vm_network_name = "VM Network"
```

---

### 5. `default_template_uuid`

Default template UUID for cloned Linux VMs.

```hcl
variable "default_template_uuid" {
  description = "Default template UUID for cloned Linux VMs."
  type        = string
  default     = null
}
```

**example:**

```hcl
default_template_uuid = null
```

> [!NOTE]
> In the current module implementation, VM cloning is controlled by `template_key`, which resolves a template from the `templates` map.  
> `default_template_uuid` is defined as an input variable but is not directly used in the current `main.tf`.

---

### 6. `templates`

Map of existing vSphere VM templates to read and use as clone sources.

```hcl
variable "templates" {
  description = "Map of existing vSphere VM templates."
  type = map(object({
    name   = string
    folder = optional(string)
  }))
  default = {}
}
```

**example:**

```hcl
templates = {
  ubuntu = {
    name   = "ubuntu-22-template"
    folder = "Templates"
  }
}
```

**fields:**

| Field | Description |
|------|-------------|
| `name` | Existing vSphere template name. |
| `folder` | Optional folder where the template is located. |

> [!IMPORTANT]
> The map key is used by VMs through `template_key`.  
> For example, `template_key = "ubuntu"` tells the VM to clone from `templates["ubuntu"]`.

---

### 7. `guest_os_customizations`

Map of Guest OS Customization Specifications to create.

```hcl
variable "guest_os_customizations" {
  description = "Map of guest OS customization specs."
  type = map(object({
    name        = string
    type        = optional(string, "Linux")
    description = optional(string, "")

    linux_options = object({
      host_name    = string
      domain       = string
      hw_clock_utc = optional(bool, true)
      script_text  = optional(string)
      script_path  = optional(string)
    })

    network_interfaces = optional(list(object({
      ipv4_address = optional(string)
      ipv4_netmask = optional(number)
    })), [])

    ipv4_gateway    = optional(string)
    dns_server_list = optional(list(string), [])
    dns_suffix_list = optional(list(string), [])
    timeout         = optional(number, 30)
  }))
  default = {}
}
```

**example:**

```hcl
guest_os_customizations = {
  ops01 = {
    name        = "ops01-customization"
    type        = "Linux"
    description = "Guest customization for ops01"

    linux_options = {
      host_name    = "ops01"
      domain       = "lab.local"
      hw_clock_utc = true
      script_text  = <<-EOF
        #!/bin/bash
        echo "VM customized by Terraform" > /etc/motd
      EOF
    }

    network_interfaces = [
      {
        ipv4_address = "10.10.30.10"
        ipv4_netmask = 24
      }
    ]

    ipv4_gateway    = "10.10.30.1"
    dns_server_list = ["10.10.30.1"]
    dns_suffix_list = ["lab.local"]
    timeout         = 30
  }
}
```

**fields:**

| Field | Description |
|------|-------------|
| `name` | Name of the guest customization spec in vSphere. |
| `type` | Guest OS type. Defaults to `Linux`. |
| `description` | Optional description. |
| `linux_options.host_name` | Guest hostname to apply during customization. |
| `linux_options.domain` | Guest DNS domain. |
| `linux_options.hw_clock_utc` | Whether the hardware clock uses UTC. Defaults to `true`. |
| `linux_options.script_text` | Inline Linux customization script. |
| `linux_options.script_path` | Relative script path loaded from `${path.root}`. |
| `network_interfaces` | Optional list of static network interface configurations. |
| `ipv4_gateway` | Optional default IPv4 gateway. |
| `dns_server_list` | Optional DNS server list. |
| `dns_suffix_list` | Optional DNS suffix list. |
| `timeout` | Customization timeout used during clone. Defaults to `30`. |

> [!IMPORTANT]
> `script_text` takes priority over `script_path`.  
> If `script_text` is not provided, the module attempts to read `script_path` using `file("${path.root}/${each.value.linux_options.script_path}")`.

---

### 8. `vms`

Map of virtual machines to create.

```hcl
variable "vms" {
  description = "Map of VMs to create."
  type = map(object({
    name             = string
    folder           = optional(string)
    resource_pool_id = optional(string)
    datastore_id     = optional(string)

    template_key            = optional(string)
    guest_customization_key = optional(string)

    num_cpus = number
    memory   = number
    guest_id = optional(string, "ubuntu64Guest")

    firmware = optional(string, "bios")

    wait_for_guest_ip_timeout   = optional(number, 0)
    wait_for_guest_net_timeout  = optional(number, 0)
    wait_for_guest_net_routable = optional(bool, false)

    networks = list(object({
      network_id = string
      adapter_type = optional(string, "vmxnet3")
    }))

    disks = list(object({
      label            = string
      size             = number
      thin_provisioned = optional(bool, true)
      unit_number      = optional(number)
    }))

    tags         = optional(list(string), [])
    annotation   = optional(string, null)
    extra_config = optional(map(string), {})
  }))
}
```

**example:**

```hcl
vms = {
  app01 = {
    name                    = "app01"
    folder                  = "Linux-VMs"
    template_key            = "ubuntu"
    guest_customization_key = "app01"

    num_cpus = 2
    memory   = 2048

    networks = [
      {
        network_id   = module.networking.groups_details["k8s_net"].network_id
        adapter_type = "vmxnet3"
      }
    ]

    disks = [
      {
        label            = "disk0"
        size             = 30
        thin_provisioned = true
      }
    ]

    tags       = []
    annotation = "Application VM"
    extra_config = {}
  }
}
```

**fields:**

| Field | Description |
|------|-------------|
| `name` | VM name in vSphere. |
| `folder` | Optional vSphere folder path. |
| `resource_pool_id` | Optional VM-specific resource pool ID. Defaults to `default_resource_pool_id`. |
| `datastore_id` | Optional VM-specific datastore ID. Defaults to the resolved `default_ds_name`. |
| `template_key` | Optional key from the `templates` map. If set, the VM is cloned from that template. |
| `guest_customization_key` | Optional key from `guest_os_customizations`. Used during clone customization. |
| `num_cpus` | Number of vCPUs. |
| `memory` | VM memory in MB. |
| `guest_id` | Optional guest OS identifier. Defaults to `ubuntu64Guest`. |
| `firmware` | VM firmware type. Defaults to `bios`. |
| `wait_for_guest_ip_timeout` | Time to wait for VMware Tools to report a guest IP. Defaults to `0`. |
| `wait_for_guest_net_timeout` | Time to wait for guest networking. Defaults to `0`. |
| `wait_for_guest_net_routable` | Whether the reported guest network must be routable. Defaults to `false`. |
| `networks` | List of VM network interfaces. Each entry requires `network_id`. |
| `disks` | List of disks to create/attach to the VM. |
| `tags` | Optional list of vSphere tag IDs. |
| `annotation` | Optional VM annotation. |
| `extra_config` | Optional VMX advanced configuration map. |

> [!IMPORTANT]
> If `template_key` is provided, it must exist in `templates`.  
> If `guest_customization_key` is provided, it must exist in `guest_os_customizations`.

<br /> <br />

## Resources

| Name | Type |
|------|------|
| [data.vsphere_datastore.datastore](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/data-sources/datastore) | data source |
| [data.vsphere_network.vm_network](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/data-sources/network) | data source |
| [data.vsphere_virtual_machine.template](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/data-sources/virtual_machine) | data source |
| [vsphere_guest_os_customization.spec](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/guest_os_customization) | resource |
| [vsphere_virtual_machine.vm](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/virtual_machine) | resource |

<br />

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_default_resource_pool_id"></a> [default_resource_pool_id](#input_default_resource_pool_id) | Default resource pool for VMs. | `string` | n/a | yes |
| <a name="input_default_ds_name"></a> [default_ds_name](#input_default_ds_name) | Default datastore name for VMs. | `string` | n/a | yes |
| <a name="input_datacenter_moid"></a> [datacenter_moid](#input_datacenter_moid) | Datacenter MOID used to resolve datastore, network, and templates. | `string` | n/a | yes |
| <a name="input_vm_network_name"></a> [vm_network_name](#input_vm_network_name) | Base network name resolved by the module. | `string` | n/a | yes |
| <a name="input_default_template_uuid"></a> [default_template_uuid](#input_default_template_uuid) | Default template UUID for cloned Linux VMs. Defined but not directly used in the current implementation. | `string` | `null` | no |
| <a name="input_templates"></a> [templates](#input_templates) | Map of existing vSphere VM templates. | `map(object({ name = string folder = optional(string) }))` | `{}` | no |
| <a name="input_guest_os_customizations"></a> [guest_os_customizations](#input_guest_os_customizations) | Map of guest OS customization specs. | `map(object({ name = string type = optional(string, "Linux") description = optional(string, "") linux_options = object({ host_name = string domain = string hw_clock_utc = optional(bool, true) script_text = optional(string) script_path = optional(string) }) network_interfaces = optional(list(object({ ipv4_address = optional(string) ipv4_netmask = optional(number) })), []) ipv4_gateway = optional(string) dns_server_list = optional(list(string), []) dns_suffix_list = optional(list(string), []) timeout = optional(number, 30) }))` | `{}` | no |
| <a name="input_vms"></a> [vms](#input_vms) | Map of VMs to create. | `map(object({ name = string folder = optional(string) resource_pool_id = optional(string) datastore_id = optional(string) template_key = optional(string) guest_customization_key = optional(string) num_cpus = number memory = number guest_id = optional(string, "ubuntu64Guest") firmware = optional(string, "bios") wait_for_guest_ip_timeout = optional(number, 0) wait_for_guest_net_timeout = optional(number, 0) wait_for_guest_net_routable = optional(bool, false) networks = list(object({ network_id = string adapter_type = optional(string, "vmxnet3") })) disks = list(object({ label = string size = number thin_provisioned = optional(bool, true) unit_number = optional(number) })) tags = optional(list(string), []) annotation = optional(string, null) extra_config = optional(map(string), {}) }))` | n/a | yes |

<br />

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_vm_ids"></a> [vm_ids](#output_vm_ids) | VM IDs by key. |
| <a name="output_vm_names"></a> [vm_names](#output_vm_names) | VM names by key. |
| <a name="output_vm_default_ips"></a> [vm_default_ips](#output_vm_default_ips) | Default IPs by key, if VMware Tools reports them. |
| <a name="output_vm_network_id"></a> [vm_network_id](#output_vm_network_id) | Resolved base VM network ID. |
| <a name="output_datastore_id"></a> [datastore_id](#output_datastore_id) | Resolved datastore ID. |
| <a name="output_template_details"></a> [template_details](#output_template_details) | Resolved vSphere template attributes by template key. |
| <a name="output_template_ids"></a> [template_ids](#output_template_ids) | Resolved template UUIDs by template key. |
| <a name="output_guest_customization_ids"></a> [guest_customization_ids](#output_guest_customization_ids) | Guest OS customization spec IDs by key. |

<br />

## Requirements

| Name | Version |
|------|---------|
| Terraform | `>= 1.3` |
| vSphere provider | `>= 2.15.2` |
