# vSphere datacenter created in vCenter environment
data "vsphere_host_thumbprint" "thumbprint" {
  address  = var.esxi_host
  insecure = true
}
resource "vsphere_datacenter" "my_datacenter" {
  name = var.datacenter
}

resource "vsphere_host" "esx-host" {
  hostname   = var.esxi_host
  username   = var.esxi_user
  password   = var.esxi_passwd
  license    = var.license
  thumbprint = data.vsphere_host_thumbprint.thumbprint.id
  datacenter = vsphere_datacenter.my_datacenter.moid
  services {
    ntpd {
      enabled     = var.ntpd_enabled
      policy      = var.ntpd_policy
      ntp_servers = var.ntp_servers
    }
  }
  # dependency on vsphere_datacenter
  depends_on = [vsphere_datacenter.my_datacenter]
}

data "vsphere_resource_pool" "pool" {
  name          = format("%s/Resources", var.esxi_host)
  datacenter_id = vsphere_datacenter.my_datacenter.moid
  depends_on    = [vsphere_host.esx-host]
}

resource "vsphere_resource_pool" "res_pool" {
  name                    = var.rp_name
  parent_resource_pool_id = data.vsphere_resource_pool.pool.id
  depends_on              = [vsphere_host.esx-host]
}

resource "vsphere_tag_category" "category" {
  for_each = var.tag_categories_configmap

  name             = each.value.name
  description      = each.value.description
  cardinality      = each.value.cardinality
  associable_types = each.value.associable_types
}

resource "vsphere_tag" "tag" {
  for_each = var.tags_configmap

  name        = each.value.name
  description = each.value.description
  category_id = vsphere_tag_category.category[each.value.category_key].id
}

resource "vsphere_folder" "vs_f" {
  for_each = var.vs_folders_configmap

  path          = each.value.path
  type          = each.value.type
  datacenter_id = vsphere_datacenter.my_datacenter.moid

  tags = [
    for tag_key in each.value.tag_keys :
    vsphere_tag.tag[tag_key].id
  ]

  depends_on = [
    vsphere_datacenter.my_datacenter,
    vsphere_tag.tag
  ]
}
