
variable "default_resource_pool_id" {
  description = "Default resource pool for VMs."
  type        = string
}

variable "default_ds_name" {
  description = "Default datastore name for VMs."
  type        = string
}

variable "datacenter_moid" {
  description = "datacenter moid."
  type        = string
}
variable "vm_network_name" {
  description = "base network name."
  type        = string
}

variable "default_template_uuid" {
  description = "Default template UUID for cloned Linux VMs."
  type        = string
  default     = null
}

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
