data "vsphere_datastore" "datastore" {
  name          = var.default_ds_name
  datacenter_id = var.datacenter_moid
}
data "vsphere_network" "vm_network" {
  name          = var.vm_network_name
  datacenter_id = var.datacenter_moid
}

data "vsphere_virtual_machine" "template" {
  for_each = var.templates

  name          = each.value.name
  folder        = try(each.value.folder, null)
  datacenter_id = var.datacenter_moid
}
resource "vsphere_guest_os_customization" "spec" {
  for_each = var.guest_os_customizations

  name        = each.value.name
  type        = try(each.value.type, "Linux")
  description = try(each.value.description, "")

  spec {
    linux_options {
      host_name    = each.value.linux_options.host_name
      domain       = each.value.linux_options.domain
      hw_clock_utc = try(each.value.linux_options.hw_clock_utc, true)

      # ${path.root}
      script_text = coalesce(
        try(each.value.linux_options.script_text, null),
        try(file("${path.root}/${each.value.linux_options.script_path}"), null),
        ""
      )
    }

    dynamic "network_interface" {
      for_each = try(each.value.network_interfaces, [])

      content {
        ipv4_address = try(network_interface.value.ipv4_address, null)
        ipv4_netmask = try(network_interface.value.ipv4_netmask, null)
      }
    }

    ipv4_gateway    = try(each.value.ipv4_gateway, null)
    dns_server_list = try(each.value.dns_server_list, [])
    dns_suffix_list = try(each.value.dns_suffix_list, [])
  }
}

resource "vsphere_virtual_machine" "vm" {
  for_each = var.vms

  name             = each.value.name
  folder           = try(each.value.folder, null)
  resource_pool_id = coalesce(try(each.value.resource_pool_id, null), var.default_resource_pool_id)
  datastore_id     = coalesce(try(each.value.datastore_id, null), data.vsphere_datastore.datastore.id)

  num_cpus = each.value.num_cpus
  memory   = each.value.memory

  guest_id = coalesce(
    try(each.value.guest_id, null),
    try(local.template_details[each.value.template_key].guest_id, null),
    "ubuntu64Guest"
  )

  scsi_type = coalesce(
    try(each.value.scsi_type, null),
    try(local.template_details[each.value.template_key].scsi_type, null),
    "pvscsi"
  )

  firmware = coalesce(
    try(each.value.firmware, null),
    try(local.template_details[each.value.template_key].firmware, null),
    "bios"
  )

  wait_for_guest_ip_timeout   = try(each.value.wait_for_guest_ip_timeout, 0)
  wait_for_guest_net_timeout  = try(each.value.wait_for_guest_net_timeout, 0)
  wait_for_guest_net_routable = try(each.value.wait_for_guest_net_routable, false)

  annotation = each.value.annotation
  tags       = each.value.tags

  dynamic "network_interface" {
    for_each = each.value.networks

    content {
      network_id = network_interface.value.network_id
      adapter_type = coalesce(
        try(network_interface.value.adapter_type, null),
        try(local.template_details[each.value.template_key].network_interface_types[network_interface.key], null),
        "vmxnet3"
      )
    }
  }

  dynamic "disk" {
    for_each = each.value.disks

    content {
      label            = disk.value.label
      size             = disk.value.size
      thin_provisioned = try(disk.value.thin_provisioned, true)
      unit_number      = try(disk.value.unit_number, disk.key)
    }
  }

  dynamic "clone" {
    for_each = try(each.value.template_key, null) == null ? [] : [1]

    content {
      template_uuid = local.template_details[each.value.template_key].id
      dynamic "customization_spec" {
        for_each = try(each.value.guest_customization_key, null) == null ? [] : [1]

        content {
          id = vsphere_guest_os_customization.spec[each.value.guest_customization_key].id
        }
      }

      timeout = try(
        var.guest_os_customizations[each.value.guest_customization_key].timeout,
        30
      )
    }
  }

  extra_config = each.value.extra_config
}
