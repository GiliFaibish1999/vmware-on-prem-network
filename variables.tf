

################
# Vcenter vars #
################

variable "user" {
  description = "The username of the VMware user we use"
  type        = string
}

variable "password" {
  description = "The password of the VMware user we use"
  type        = string
}

variable "vcenter" {
  description = "The vmware ip we use"
  type        = string
}

###################
# Datacenter vars #
###################

variable "dc_name" {
  description = "The name of the datacenter"
  type        = string
}

######################
# Resource pool vars #
######################
variable "rp_name" {
  description = "The name of the resource pool"
  type        = string
}

##################
# ESXi host vars #
##################

variable "esxi_user" {
  description = "The name of the esxi user"
  type        = string
  default     = "root"
}

variable "esxi_passwd" {
  description = "The password of the esxi user"
  type        = string
}
variable "esxi_host" {
  description = "The esxi host ip we use"
  type        = string
}
variable "license" {
  description = "The esxi host ip we use"
  type        = string
  default     = "00000-00000-00000-00000-00000"
}

variable "ntpd_enabled" {
  description = "ntpd service"
  type        = bool
  default     = true
}

variable "ntpd_policy" {
  description = "ntpd policy"
  type        = string
}

variable "ntp_servers" {
  description = "ntpd servers"
  type        = list(string)
}

###################
# Networking vars #
###################
variable "switches_configmap" {
  description = "Map of vSwitch definitions."
  type = map(object({
    name             = string
    host_key         = string
    network_adapters = list(string)
    active_nics      = list(string)
    standby_nics     = list(string)
  }))
}

variable "port_groups_configmap" {
  description = "Map of port group definitions."
  type = map(object({
    name              = string
    host_key          = string
    switch_key        = string
    vlan_id           = optional(number, 0)
    allow_promiscuous = optional(bool, false)
  }))
}

#########################
# Folders and tags vars #
#########################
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

variable "tags_configmap" {
  description = "Map of vSphere tags."
  type = map(object({
    name         = string
    description  = optional(string, "")
    category_key = string
  }))
  default = {}
}

variable "vs_folders_configmap" {
  description = "A map that defines vSphere folders."
  type = map(object({
    path     = string
    type     = string
    tag_keys = optional(list(string), [])
  }))
  default = {}
}

#########################
# Virtual Machines vars #
#########################
variable "vms" {
  description = "Map of VMs to create."
  type = map(object({
    name             = string
    folder_key       = optional(string)
    folder           = optional(string)
    resource_pool_id = optional(string)
    datastore_id     = optional(string)

    template_key = optional(string)

    guest_customization_key = optional(string)

    num_cpus = number
    memory   = number
    guest_id = optional(string, "ubuntu64Guest")

    firmware = optional(string, "bios")

    wait_for_guest_ip_timeout   = optional(number, 0)
    wait_for_guest_net_timeout  = optional(number, 0)
    wait_for_guest_net_routable = optional(bool, false)

    networks = list(object({
      network_key  = string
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

variable "default_template_uuid" {
  description = "Default template UUID for cloned Linux VMs."
  type        = string
  default     = null
}

variable "ds_name" {
  description = "The name of the store"
  type        = string
}

variable "vm_network_name" {
  description = "Existing vSphere VM Network name for external/WAN access."
  type        = string
  default     = "VM Network"
}

variable "templates" {
  description = "Map of existing vSphere VM templates."
  type = map(object({
    name   = string
    folder = optional(string)
  }))
  default = {}
}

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
