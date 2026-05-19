locals {
  groups_details = {
    for k, pg in vsphere_host_port_group.pg : k => {
      id              = pg.id
      name            = pg.name
      network_id      = data.vsphere_network.pg_network[k].id
      computed_policy = pg.computed_policy
      key             = pg.key
      ports           = pg.ports
    }
  }

  switches_details = {
    for k, sw in vsphere_host_virtual_switch.sw : k => {
      id    = sw.id
      mtu   = sw.mtu
      ports = sw.number_of_ports
    }
  }
}
