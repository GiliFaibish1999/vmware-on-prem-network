module "networking" {
  source        = "./modules/networking"
  datacenter_id = local.datacenter_moid
  host_ids = {
    main = local.esxi_host_id
  }
  switches_configmap    = var.switches_configmap
  port_groups_configmap = var.port_groups_configmap

  depends_on = [
    module.datacenter
  ]
}
