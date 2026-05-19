locals {
  template_details = {
    for k, t in data.vsphere_virtual_machine.template : k => {
      id                      = t.id
      guest_id                = t.guest_id
      scsi_type               = t.scsi_type
      firmware                = t.firmware
      disks                   = t.disks
      network_interface_types = t.network_interface_types
    }
  }
}