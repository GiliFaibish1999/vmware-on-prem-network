################
## Networking ##
################

switches_configmap = {
  lab = {
    name             = "vSwitch-lab"
    host_key         = "main"
    network_adapters = []
    active_nics      = []
    standby_nics     = []
  }
}

port_groups_configmap = {
  k8s = {
    name              = "K8S-NET"
    host_key          = "main"
    switch_key        = "lab"
    vlan_id           = 10
    allow_promiscuous = true
  },
  data = {
    name              = "DATA-NET"
    host_key          = "main"
    switch_key        = "lab"
    vlan_id           = 20
    allow_promiscuous = true
  },
  ops = {
    name              = "OPS-NET"
    host_key          = "main"
    switch_key        = "lab"
    vlan_id           = 30
    allow_promiscuous = true
  }
}
