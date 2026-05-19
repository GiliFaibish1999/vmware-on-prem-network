

############
## Locals ##
############
locals {
  datacenter_id   = module.datacenter.datacenter_id
  datacenter_moid = module.datacenter.datacenter_moid
  esxi_host_id    = module.datacenter.esxi_host_id
  esxi_host_name  = module.datacenter.esxi_host_name

  port_groups_data = module.networking.groups_details
  switches_data    = module.networking.switches_details

  resource_pool_id        = module.datacenter.resource_pool_id
  parent_resource_pool_id = module.datacenter.parent_resource_pool_id
  tag_category_details    = module.datacenter.tag_category_details
  tag_details             = module.datacenter.tag_details
  folders_details         = module.datacenter.folders_details

  datastore_id            = module.vms.datastore_id
  template_details        = module.vms.template_details
  template_ids            = module.vms.template_ids
  guest_customization_ids = module.vms.guest_customization_ids

  vm_network_ids = merge(
    {
      vm_network = module.vms.vm_network_id
    },
    {
      for k, pg in module.networking.groups_details :
      k => pg.network_id
    }
  )

  vms_rendered = {
    for vm_key, vm in var.vms : vm_key => {
      name = vm.name

      folder = (
        try(vm.folder_key, null) != null
        ? local.folders_details[vm.folder_key].path
        : try(vm.folder, null)
      )

      resource_pool_id = try(vm.resource_pool_id, null)
      datastore_id     = try(vm.datastore_id, null)

      template_key = try(vm.template_key, null)

      guest_customization_key = try(vm.guest_customization_key, null)

      num_cpus = vm.num_cpus
      memory   = vm.memory
      guest_id = try(vm.guest_id, null)

      firmware = try(vm.firmware, null)

      networks = [
        for n in vm.networks : {
          network_id   = local.vm_network_ids[n.network_key]
          adapter_type = try(n.adapter_type, "vmxnet3")
        }
      ]

      disks = vm.disks

      tags = try(
        [
          for tag_key in vm.tag_keys :
          local.tag_details[tag_key].id
        ],
        try(vm.tags, [])
      )

      annotation   = try(vm.annotation, null)
      extra_config = try(vm.extra_config, {})
    }
  }

}
