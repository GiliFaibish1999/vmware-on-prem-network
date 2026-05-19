variable "datacenter" {
  description = "The name of the datacenter"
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

variable "rp_name" {
  description = "The name of the resource pool"
  type        = string
}