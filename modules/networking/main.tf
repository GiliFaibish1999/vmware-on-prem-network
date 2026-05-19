resource "vsphere_host_virtual_switch" "sw" {
  for_each         = var.switches_configmap
  name             = each.value.name
  host_system_id   = var.host_ids[each.value.host_key]
  network_adapters = each.value.network_adapters
  active_nics      = each.value.active_nics
  standby_nics     = each.value.standby_nics
}

resource "vsphere_host_port_group" "pg" {
  for_each            = var.port_groups_configmap
  name                = each.value.name
  host_system_id      = var.host_ids[each.value.host_key]
  virtual_switch_name = vsphere_host_virtual_switch.sw[each.value.switch_key].name
  vlan_id             = each.value.vlan_id
  allow_promiscuous   = each.value.allow_promiscuous
}

# Resolve created standard port groups into VM-usable vSphere network IDs.
# This is needed because vsphere_host_port_group.id is NOT a VM network_id.
data "vsphere_network" "pg_network" {
  for_each = vsphere_host_port_group.pg

  name          = each.value.name
  datacenter_id = var.datacenter_id

  depends_on = [
    vsphere_host_port_group.pg
  ]
}
