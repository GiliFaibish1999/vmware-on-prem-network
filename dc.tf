module "datacenter" {
  source                   = "./modules/datacenter"
  datacenter               = var.dc_name
  esxi_host                = var.esxi_host
  esxi_user                = var.esxi_user
  esxi_passwd              = var.esxi_passwd
  license                  = var.license
  ntpd_enabled             = var.ntpd_enabled
  ntpd_policy              = var.ntpd_policy
  ntp_servers              = var.ntp_servers
  rp_name                  = var.rp_name
  tag_categories_configmap = var.tag_categories_configmap
  tags_configmap           = var.tags_configmap
  vs_folders_configmap     = var.vs_folders_configmap
}
