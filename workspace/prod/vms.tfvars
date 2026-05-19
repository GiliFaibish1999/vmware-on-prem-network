

ds_name         = "datastore1"
vm_network_name = "VM Network"

templates = {
  jammy = {
    name = "jammy-vm"
  }
}

guest_os_customizations = {
  fw01-c = {
    name        = "fw01-linux-spec"
    type        = "Linux"
    description = "Guest customization for fw01"

    linux_options = {
      host_name    = "fw01"
      domain       = "lab.local"
      hw_clock_utc = true

      # This file is read by Terraform and inserted into script_text.
      script_path = "/vms-scripts/firewall/customize.sh"
    }

    network_interfaces = [
      {
        # NIC1: VM Network / WAN
        # Empty = DHCP
      },
      {
        # NIC2: K8S-NET
        ipv4_address = "10.10.10.1"
        ipv4_netmask = 24
      },
      {
        # NIC3: DATA-NET
        ipv4_address = "10.10.20.1"
        ipv4_netmask = 24
      },
      {
        # NIC4: OPS-NET
        ipv4_address = "10.10.30.1"
        ipv4_netmask = 24
      }
    ]

    dns_server_list = ["1.1.1.1", "8.8.8.8"]
    dns_suffix_list = ["lab.local"]

    timeout = 30
  },
  db01-c = {
    name        = "db01-linux-spec"
    type        = "Linux"
    description = "Guest customization for db01 PostgreSQL database VM"

    linux_options = {
      host_name    = "db01"
      domain       = "lab.local"
      hw_clock_utc = true

      # This file is read by Terraform and inserted into script_text.
      script_path = "/vms-scripts/db/customize.sh"
    }

    network_interfaces = [
      {
        # NIC1: DATA-NET
        ipv4_address = "10.10.20.10"
        ipv4_netmask = 24
      }
    ]

    ipv4_gateway    = "10.10.20.1"
    dns_server_list = ["1.1.1.1", "8.8.8.8"]
    dns_suffix_list = ["lab.local"]

    timeout = 30
  },
  k8s-cp1-c = {
    name        = "k8s-cp1-linux-spec"
    type        = "Linux"
    description = "Guest customization for k8s-cp1 k3s control plane"

    linux_options = {
      host_name    = "k8s-cp1"
      domain       = "lab.local"
      hw_clock_utc = true

      script_path = "/vms-scripts/k8s/customize.sh"
    }

    network_interfaces = [
      {
        ipv4_address = "10.10.10.10"
        ipv4_netmask = 24
      }
    ]

    ipv4_gateway    = "10.10.10.1"
    dns_server_list = ["1.1.1.1", "8.8.8.8"]
    dns_suffix_list = ["lab.local"]

    timeout = 60
  },
  ops01-c = {
    name        = "ops01-linux-spec"
    type        = "Linux"
    description = "Guest customization for ops01 lightweight GUI operations VM"

    linux_options = {
      host_name    = "ops01"
      domain       = "lab.local"
      hw_clock_utc = true

      script_path = "/vms-scripts/ops/customize.sh"
    }

    network_interfaces = [
      {
        ipv4_address = "10.10.30.10"
        ipv4_netmask = 24
      }
    ]

    ipv4_gateway    = "10.10.30.1"
    dns_server_list = ["1.1.1.1", "8.8.8.8"]
    dns_suffix_list = ["lab.local"]

    timeout = 60
  }
}

vms = {
  fw01 = {
    name       = "fw01"
    folder_key = "lab_edge"

    template_key            = "jammy"
    guest_customization_key = "fw01-c"

    num_cpus = 1
    memory   = 1024
    firmware = "bios"

    networks = [
      {
        network_key = "vm_network"
      },
      {
        network_key = "k8s"
      },
      {
        network_key = "data"
      },
      {
        network_key = "ops"
      }
    ]

    disks = [
      {
        label = "disk0"
        size  = 20
      }
    ]

    tag_keys = [
      "role-edge",
      "tier-edge",
      "env-prod-lab"
    ]

    annotation = "Firewall/router VM: WAN + K8S + DATA + OPS"
  },
  db01 = {
    name       = "db01"
    folder_key = "lab_data"

    template_key            = "jammy"
    guest_customization_key = "db01-c"

    num_cpus = 2
    memory   = 4096
    firmware = "bios"

    networks = [
      {
        network_key = "data"
      }
    ]

    disks = [
      {
        label = "disk0"
        size  = 40
      }
    ]

    tag_keys = [
      "role-data",
      "tier-data",
      "env-prod-lab"
    ]

    annotation = "Database VM: PostgreSQL for Flask RBAC Honeypot app"
  },
  k8s-cp1 = {
    name       = "k8s-cp1"
    folder_key = "lab_k8s"

    template_key            = "jammy"
    guest_customization_key = "k8s-cp1-c"

    num_cpus = 2
    memory   = 3072
    firmware = "bios"

    networks = [
      {
        network_key = "k8s"
      }
    ]

    disks = [
      {
        label = "disk0"
        size  = 50
      }
    ]

    tag_keys = [
      "role-k8s",
      "tier-app",
      "env-prod-lab"
    ]

    annotation = "Kubernetes control-plane VM: k3s server and Flask RBAC Honeypot app host"
  },
  ops01 = {
    name       = "ops01"
    folder_key = "lab_ops"

    template_key            = "jammy"
    guest_customization_key = "ops01-c"

    num_cpus = 2
    memory   = 2048
    firmware = "bios"

    networks = [
      {
        network_key = "ops"
      }
    ]

    disks = [
      {
        label = "disk0"
        size  = 50
      }
    ]

    tag_keys = [
      "role-ops",
      "tier-ops",
      "env-prod-lab"
    ]

    annotation = "Operations VM: lightweight GUI browsers, kubectl, psql, and lab validation tools"
  }
}
