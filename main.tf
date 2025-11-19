terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.9"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}

# Base Debian cloud image
resource "libvirt_volume" "debian_base" {
  name   = "debian-13-base.qcow2"
  pool   = "default"
  format = "qcow2"
  create = {
    content = {
      url = "https://cloud.debian.org/images/cloud/trixie/latest/debian-13-generic-amd64.qcow2"
    }
  }
}

# VM disk with copy-on-write overlay
resource "libvirt_volume" "test_vm_disk" {
  name     = "test-vm-disk.qcow2"
  pool     = "default"
  format   = "qcow2"
  capacity = 10737418240  # 10GB
  backing_store = {
    path   = libvirt_volume.debian_base.path
    format = "qcow2"
  }
}

# Cloud-init configuration
data "template_file" "user_data" {
  template = <<-EOF
    #cloud-config
    hostname: test1
    fqdn: test1.ch.lxz.pl
    users:
      - name: debian
        sudo: ALL=(ALL) NOPASSWD:ALL
        shell: /bin/bash
        ssh_authorized_keys:
          - ${file(pathexpand("~/.ssh/id_ed25519.pub"))}
    package_update: true
    packages:
      - qemu-guest-agent
  EOF
}

data "template_file" "meta_data" {
  template = <<-EOF
    instance-id: test1
    local-hostname: test1
  EOF
}

# Cloud-init disk
resource "libvirt_cloudinit_disk" "test_vm_init" {
  name      = "test-vm-init"
  user_data = data.template_file.user_data.rendered
  meta_data = data.template_file.meta_data.rendered
}

# Upload cloud-init ISO to pool
resource "libvirt_volume" "test_vm_cloudinit" {
  name = "test-vm-init.iso"
  pool = "default"
  create = {
    content = {
      url = libvirt_cloudinit_disk.test_vm_init.path
    }
  }
}

# Virtual machine
resource "libvirt_domain" "test_vm" {
  name   = "test1"
  memory = 2147483648  # 2GB in bytes
  vcpu   = 2

  os = {
    type    = "hvm"
    arch    = "x86_64"
    machine = "q35"
  }

  features = {
    acpi = true
  }

  devices = {
    disks = [
      {
        source = {
          pool   = libvirt_volume.test_vm_disk.pool
          volume = libvirt_volume.test_vm_disk.name
        }
        target = {
          dev = "vda"
          bus = "virtio"
        }
      },
      {
        device = "cdrom"
        source = {
          pool   = libvirt_volume.test_vm_cloudinit.pool
          volume = libvirt_volume.test_vm_cloudinit.name
        }
        target = {
          dev = "sda"
          bus = "sata"
        }
      }
    ]

    interfaces = [
      {
        type = "network"
        network = {
          name = "default"
        }
        wait_for_lease = true
      }
    ]
  }
}

output "vm_name" {
  value = libvirt_domain.test_vm.name
}

output "vm_id" {
  value = libvirt_domain.test_vm.id
}