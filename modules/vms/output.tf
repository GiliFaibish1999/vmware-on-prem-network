# vSphere vms outputs
output "vm_ids" {
  description = "VM IDs by key."
  value = {
    for k, vm in vsphere_virtual_machine.vm : k => vm.id
  }
}

output "vm_names" {
  description = "VM names by key."
  value = {
    for k, vm in vsphere_virtual_machine.vm : k => vm.name
  }
}

output "vm_default_ips" {
  description = "Default IPs by key, if VMware tools reports them."
  value = {
    for k, vm in vsphere_virtual_machine.vm : k => vm.default_ip_address
  }
}

output "vm_network_id" {
  description = "VM Network ID"
  value       = data.vsphere_network.vm_network.id
}

output "datastore_id" {
  description = "datastore id"
  value       = data.vsphere_datastore.datastore.id
}

output "template_details" {
  description = "Resolved vSphere template attributes by template key."
  value       = local.template_details
}

output "template_ids" {
  description = "Resolved template UUIDs by template key."
  value = {
    for k, t in local.template_details : k => t.id
  }
}
output "guest_customization_ids" {
  description = "Guest OS customization spec IDs by key."
  value = {
    for k, spec in vsphere_guest_os_customization.spec : k => spec.id
  }
}