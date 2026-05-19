# vSphere datacenter outputs
output "datacenter_moid" {
  description = "The vSphere datacenter"
  value       = vsphere_datacenter.my_datacenter.moid
}

output "datacenter_id" {
  description = "The vSphere datacenter"
  value       = vsphere_datacenter.my_datacenter.id
}

output "esxi_host_id" {
  description = "The esxi host id"
  value       = vsphere_host.esx-host.id
}

output "esxi_host_name" {
  description = "The esxi host name"
  value       = vsphere_host.esx-host.hostname
}

output "resource_pool_id" {
  description = "The resource pool id"
  value       = vsphere_resource_pool.res_pool.id
}

output "parent_resource_pool_id" {
  description = "The host default resource pool id"
  value       = vsphere_resource_pool.res_pool.parent_resource_pool_id
}

output "tag_category_details" {
  description = "Created vSphere tag categories."
  value       = local.tag_category_details
}

output "tag_details" {
  description = "Created vSphere tags."
  value       = local.tag_details
}

output "folders_details" {
  description = "Created vSphere folders."
  value       = local.folders_details
}