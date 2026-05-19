################
# Datacenter ID
################
variable "datacenter_id" {
  description = "vSphere datacenter ID/MOID used to resolve created port groups as networks."
  type        = string
}

################
# vswitch vars #
################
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

####################
# Port Groups vars #
####################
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

################
# Host ID map  #
################
variable "host_ids" {
  description = "Map of logical host keys to vSphere host system IDs."
  type        = map(string)
}
