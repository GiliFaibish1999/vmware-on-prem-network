module "vms" {
  source = "./modules/vms"

  default_resource_pool_id = local.resource_pool_id
  default_ds_name          = var.ds_name
  vm_network_name          = var.vm_network_name
  datacenter_moid          = local.datacenter_moid

  templates = var.templates

  guest_os_customizations = var.guest_os_customizations

  vms = local.vms_rendered

  depends_on = [
    module.datacenter,
    module.networking
  ]
}
