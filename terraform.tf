
terraform {
  required_providers {
    vsphere = {
      source  = "vmware/vsphere"
      version = "2.15.2"
    }
  }
  required_version = ">= 1.5.7"
}

provider "vsphere" {
  user                 = var.user
  password             = var.password
  vsphere_server       = var.vcenter
  allow_unverified_ssl = true
}

