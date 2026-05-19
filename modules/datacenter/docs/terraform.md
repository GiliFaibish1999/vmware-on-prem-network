# Terraform vSphere Datacenter Module

This Terraform module provisions the base **vSphere datacenter layer**. 
It creates a vSphere datacenter, adds an existing ESXi host to it, configures host NTP settings, creates a dedicated resource pool, and optionally creates vSphere tag categories, tags, and inventory folders.


![](diagram-dc.png)

## Documentation Sections
1) [Usage](#usage)
2) [Variables](#variables)
3) [Resources](#resources)
4) [Inputs](#inputs)
5) [Outputs](#outputs)
6) [Requirements](#requirements)

## Usage

```hcl
module "datacenter" {
  source                   = "./modules/datacenter"
  datacenter               = var.dc_name
  esxi_host                = var.esxi_host
  esxi_user                = var.esxi_user
  esxi_passwd              = var.esxi_passwd
  license                  = var.license
  ntpd_enabled             = var.ntpd_enabled
  ntpd_policy              = var.ntpd_policy
  ntp_servers              = var.ntp_servers
  rp_name                  = var.rp_name
  tag_categories_configmap = var.tag_categories_configmap
  tags_configmap           = var.tags_configmap
  vs_folders_configmap     = var.vs_folders_configmap
}
```

<br />

## Variables

### 1. `datacenter`

The name of the vSphere datacenter to create in vCenter.

```hcl
variable "datacenter" {
  description = "The name of the datacenter"
  type        = string
}
```

**example:**

```hcl
datacenter = "HomeLab-DC"
```

### 2. `esxi_user`

The username used by Terraform/vCenter to connect to the ESXi host.

```hcl
variable "esxi_user" {
  description = "The name of the esxi user"
  type        = string
  default     = "root"
}
```

**example:**

```hcl
esxi_user = "root"
```

### 3. `esxi_passwd`

The password for the ESXi host user.

> [!CAUTION]
> This value should be passed through a secure variable mechanism, such as `terraform.tfvars`, environment variables, or a secrets manager. Do not commit real ESXi passwords to Git.

```hcl
variable "esxi_passwd" {
  description = "The password of the esxi user"
  type        = string
}
```

**example:**

```hcl
esxi_passwd = var.esxi_passwd
```

### 4. `esxi_host`

The IP address or hostname of the existing ESXi host that should be added to the vSphere datacenter.

```hcl
variable "esxi_host" {
  description = "The esxi host ip we use"
  type        = string
}
```

**example:**

```hcl
esxi_host = "192.168.1.126"
```

### 5. `license`

The ESXi license key to assign to the host.

```hcl
variable "license" {
  description = "The esxi host ip we use"
  type        = string
  default     = "00000-00000-00000-00000-00000"
}
```

**example:**

```hcl
license = "00000-00000-00000-00000-00000"
```

### 6. `ntpd_enabled`

Controls whether the ESXi host NTP service is enabled.

```hcl
variable "ntpd_enabled" {
  description = "ntpd service"
  type        = bool
  default     = true
}
```

**example:**

```hcl
ntpd_enabled = true
```

### 7. `ntpd_policy`

The startup policy for the ESXi host NTP service.

```hcl
variable "ntpd_policy" {
  description = "ntpd policy"
  type        = string
}
```

**example:**

```hcl
ntpd_policy = "on"
```

### 8. `ntp_servers`

List of NTP servers to configure on the ESXi host.

```hcl
variable "ntp_servers" {
  description = "ntpd servers"
  type        = list(string)
}
```

**example:**

```hcl
ntp_servers = [
  "0.pool.ntp.org",
  "1.pool.ntp.org",
  "2.pool.ntp.org"
]
```

### 9. `rp_name`

The name of the resource pool to create under the ESXi host's default resource pool.

```hcl
variable "rp_name" {
  description = "The name of the resource pool"
  type        = string
}
```

**example:**

```hcl
rp_name = "lab-resource-pool"
```

### 10. `tag_categories_configmap`

Map of vSphere tag categories to create.

> [!IMPORTANT]
> The map key is used internally by this module. Tags reference a category using `category_key`, so the `category_key` value in `tags_configmap` must match one of the keys in `tag_categories_configmap`.

```hcl
variable "tag_categories_configmap" {
  description = "Map of vSphere tag categories."
  type = map(object({
    name             = string
    description      = optional(string, "")
    cardinality      = string
    associable_types = list(string)
  }))
  default = {}
}
```

**example:**

```hcl
tag_categories_configmap = {
  environment = {
    name             = "Environment"
    description      = "Environment classification for lab resources"
    cardinality      = "SINGLE"
    associable_types = ["VirtualMachine", "Folder", "Datastore", "HostSystem", "ResourcePool"]
  }
  role = {
    name             = "Role"
    description      = "Functional role of the object"
    cardinality      = "MULTIPLE"
    associable_types = ["VirtualMachine", "Folder", "Datastore", "HostSystem", "ResourcePool"]
  }
}
```

### 11. `tags_configmap`

Map of vSphere tags to create.

> [!IMPORTANT]
> Each tag must reference an existing category key from `tag_categories_configmap` using `category_key`.

```hcl
variable "tags_configmap" {
  description = "Map of vSphere tags."
  type = map(object({
    name         = string
    description  = optional(string, "")
    category_key = string
  }))
  default = {}
}
```

**example:**

```hcl
tags_configmap = {
  lab = {
    name         = "lab"
    description  = "Home lab resource"
    category_key = "environment"
  }
  linux = {
    name         = "linux"
    description  = "Linux workload"
    category_key = "role"
  }
}
```

### 12. `vs_folders_configmap`

Map of vSphere folders to create inside the datacenter.

> [!IMPORTANT]
> Folder `tag_keys` must reference keys from `tags_configmap`. Folder `type` should match the vSphere inventory type you want to organize, such as `vm`, `host`, `datastore`, or `network`.

```hcl
variable "vs_folders_configmap" {
  description = "A map that defines vSphere folders."
  type = map(object({
    path     = string
    type     = string
    tag_keys = optional(list(string), [])
  }))
  default = {}
}
```

**example:**

```hcl
vs_folders_configmap = {
  linux_vms = {
    path     = "Linux-VMs"
    type     = "vm"
    tag_keys = ["lab", "linux"]
  }
  infrastructure = {
    path     = "Infrastructure"
    type     = "vm"
    tag_keys = ["lab", "infra"]
  }
}
```

<br /> <br />

## Resources

| Name | Type |
|------|------|
| [vsphere_host_thumbprint.thumbprint](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/data-sources/host_thumbprint) | data source |
| [vsphere_resource_pool.pool](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/data-sources/resource_pool) | data source |
| [vsphere_datacenter.my_datacenter](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/datacenter) | resource |
| [vsphere_host.esx-host](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/host) | resource |
| [vsphere_resource_pool.res_pool](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/resource_pool) | resource |
| [vsphere_tag_category.category](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/tag_category) | resource |
| [vsphere_tag.tag](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/tag) | resource |
| [vsphere_folder.vs_f](https://registry.terraform.io/providers/vmware/vsphere/latest/docs/resources/folder) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_datacenter"></a> [datacenter](#input_datacenter) | The name of the vSphere datacenter to create. | `string` | n/a | yes |
| <a name="input_esxi_host"></a> [esxi_host](#input_esxi_host) | The ESXi host IP address or hostname to add to the datacenter. | `string` | n/a | yes |
| <a name="input_esxi_passwd"></a> [esxi_passwd](#input_esxi_passwd) | Password for the ESXi user. | `string` | n/a | yes |
| <a name="input_ntpd_policy"></a> [ntpd_policy](#input_ntpd_policy) | Startup policy for the ESXi NTP service. | `string` | n/a | yes |
| <a name="input_ntp_servers"></a> [ntp_servers](#input_ntp_servers) | List of NTP servers to configure on the ESXi host. | `list(string)` | n/a | yes |
| <a name="input_rp_name"></a> [rp_name](#input_rp_name) | Name of the resource pool to create. | `string` | n/a | yes |
| <a name="input_esxi_user"></a> [esxi_user](#input_esxi_user) | Username used to connect to the ESXi host. | `string` | `"root"` | no |
| <a name="input_license"></a> [license](#input_license) | ESXi license key to apply to the host. | `string` | `"00000-00000-00000-00000-00000"` | no |
| <a name="input_ntpd_enabled"></a> [ntpd_enabled](#input_ntpd_enabled) | Whether to enable the ESXi NTP service. | `bool` | `true` | no |
| <a name="input_tag_categories_configmap"></a> [tag_categories_configmap](#input_tag_categories_configmap) | Map of vSphere tag categories to create. | `map(object({ name = string description = optional(string, "") cardinality = string associable_types = list(string) }))` | `{}` | no |
| <a name="input_tags_configmap"></a> [tags_configmap](#input_tags_configmap) | Map of vSphere tags to create. | `map(object({ name = string description = optional(string, "") category_key = string }))` | `{}` | no |
| <a name="input_vs_folders_configmap"></a> [vs_folders_configmap](#input_vs_folders_configmap) | Map of vSphere folders to create and optionally tag. | `map(object({ path = string type = string tag_keys = optional(list(string), []) }))` | `{}` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_datacenter_moid"></a> [datacenter_moid](#output_datacenter_moid) | Managed object ID of the created vSphere datacenter. |
| <a name="output_datacenter_id"></a> [datacenter_id](#output_datacenter_id) | ID of the created vSphere datacenter. |
| <a name="output_esxi_host_id"></a> [esxi_host_id](#output_esxi_host_id) | ID of the ESXi host added to the datacenter. |
| <a name="output_esxi_host_name"></a> [esxi_host_name](#output_esxi_host_name) | Hostname of the ESXi host. |
| <a name="output_resource_pool_id"></a> [resource_pool_id](#output_resource_pool_id) | ID of the created resource pool. |
| <a name="output_parent_resource_pool_id"></a> [parent_resource_pool_id](#output_parent_resource_pool_id) | ID of the parent/default host resource pool. |
| <a name="output_tag_category_details"></a> [tag_category_details](#output_tag_category_details) | Details of created vSphere tag categories, including ID, name, cardinality, and associable types. |
| <a name="output_tag_details"></a> [tag_details](#output_tag_details) | Details of created vSphere tags, including ID, name, and category ID. |
| <a name="output_folders_details"></a> [folders_details](#output_folders_details) | Details of created vSphere folders, including path, type, tag keys, and tag IDs. |

## Requirements

| Name | Version |
|------|---------|
| terraform | `>= 1.3`  |
| vsphere provider | `>= 2.15.2` |

