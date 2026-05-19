

################
## Datacenter ##
################
dc_name      = "datacenter1"
esxi_host    = "192.168.x.xxx"
esxi_user    = "root"
esxi_passwd  = "********"
ntpd_enabled = true
ntpd_policy  = "on"
ntp_servers  = ["0.pool.ntp.org", "1.pool.ntp.org", "2.pool.ntp.org"]
rp_name      = "rp-lab-workloads"

####################
## Tag Categories ##
####################

tag_categories_configmap = {
  role = {
    name        = "lab-role"
    description = "Role of the lab object"
    cardinality = "MULTIPLE"

    associable_types = [
      "Folder",
      "VirtualMachine",
      "ResourcePool"
    ]
  }

  tier = {
    name        = "lab-tier"
    description = "Architecture tier of the lab object"
    cardinality = "MULTIPLE"

    associable_types = [
      "Folder",
      "VirtualMachine",
      "ResourcePool"
    ]
  }

  env = {
    name        = "lab-env"
    description = "Environment classification"
    cardinality = "SINGLE"

    associable_types = [
      "Folder",
      "VirtualMachine",
      "ResourcePool"
    ]
  }
}

##########
## Tags ##
##########

tags_configmap = {
  role-edge = {
    name         = "edge"
    description  = "Firewall, router, ingress, or perimeter component"
    category_key = "role"
  }

  role-k8s = {
    name         = "kubernetes"
    description  = "Kubernetes control plane or worker component"
    category_key = "role"
  }

  role-data = {
    name         = "database"
    description  = "Database or persistent data component"
    category_key = "role"
  }

  role-ops = {
    name         = "ops-monitoring"
    description  = "Monitoring, admin, browser testing, or operations component"
    category_key = "role"
  }

  tier-edge = {
    name         = "edge-tier"
    description  = "External-facing or routing tier"
    category_key = "tier"
  }

  tier-app = {
    name         = "app-tier"
    description  = "Application or Kubernetes workload tier"
    category_key = "tier"
  }

  tier-data = {
    name         = "data-tier"
    description  = "Internal data tier"
    category_key = "tier"
  }

  tier-ops = {
    name         = "ops-tier"
    description  = "Operations and monitoring tier"
    category_key = "tier"
  }

  env-prod-lab = {
    name         = "prod-lab"
    description  = "Production-style local lab"
    category_key = "env"
  }
}

#############
## Folders ##
#############

vs_folders_configmap = {
  lab_root = {
    path = "lab"
    type = "vm"
    tag_keys = [
      "env-prod-lab"
    ]
  }

  lab_edge = {
    path = "lab/edge"
    type = "vm"
    tag_keys = [
      "role-edge",
      "tier-edge",
      "env-prod-lab"
    ]
  }

  lab_k8s = {
    path = "lab/k8s"
    type = "vm"
    tag_keys = [
      "role-k8s",
      "tier-app",
      "env-prod-lab"
    ]
  }

  lab_data = {
    path = "lab/data"
    type = "vm"
    tag_keys = [
      "role-data",
      "tier-data",
      "env-prod-lab"
    ]
  }

  lab_ops = {
    path = "lab/ops"
    type = "vm"
    tag_keys = [
      "role-ops",
      "tier-ops",
      "env-prod-lab"
    ]
  }
}

