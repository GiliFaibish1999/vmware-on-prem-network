

locals {
  tag_category_details = {
    for k, c in vsphere_tag_category.category : k => {
      id               = c.id
      name             = c.name
      cardinality      = c.cardinality
      associable_types = c.associable_types
    }
  }

  tag_details = {
    for k, t in vsphere_tag.tag : k => {
      id          = t.id
      name        = t.name
      category_id = t.category_id
    }
  }

  folders_details = {
    for k, vs_f in vsphere_folder.vs_f : k => {
      id       = vs_f.id
      path     = vs_f.path
      type     = vs_f.type
      tag_keys = var.vs_folders_configmap[k].tag_keys
      tag_ids  = vs_f.tags
    }
  }
}

