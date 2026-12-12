packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = "= 1.1.4"
    }
  }
}

variable "base_image" {
  type = string
}

variable "base_sha256" {
  type = string
}

variable "build_dir" {
  type = string
}

variable "ssh_key" {
  type = string
}

variable "series" {
  type = string
}

variable "apt_snapshot" {
  type = string
}

variable "kernel_abi" {
  type = string
}

variable "containerd_version" {
  type    = string
  default = ""
}

variable "runc_version" {
  type    = string
  default = ""
}

variable "profile" {
  type    = string
  default = "base"
}

variable "accelerator" {
  type = string
}

source "qemu" "ubuntu" {
  accelerator      = var.accelerator
  disk_discard     = "unmap"
  disk_image       = true
  disk_interface   = "virtio"
  disk_size        = "12000M"
  format           = "qcow2"
  headless         = true
  iso_checksum     = "sha256:${var.base_sha256}"
  iso_url          = var.base_image
  memory           = 3072
  cpus             = 2
  net_device       = "virtio-net"
  output_directory = "${var.build_dir}/image"
  use_backing_file = false
  vm_name          = "template.qcow2"

  cd_label = "cidata"
  cd_content = {
    "meta-data" = "instance-id: cks-build\nlocal-hostname: cks-build\n"
    "user-data" = templatefile("build-user-data.yml.tftpl", {
      public_key = trimspace(file("${var.ssh_key}.pub"))
    })
  }

  qemuargs = [
    ["-cpu", var.accelerator == "kvm" ? "host" : "max"],
    ["-serial", "file:${var.build_dir}/serial.log"],
  ]

  ssh_username         = "imagebuilder"
  ssh_private_key_file = var.ssh_key
  ssh_timeout          = "12m"
  shutdown_command     = "sudo -n /tmp/cks-template/seal.sh"
}

build {
  sources = ["source.qemu.ubuntu"]

  provisioner "shell" {
    inline = ["cloud-init status --wait", "install -d /tmp/cks-template/gpu-assets"]
  }

  provisioner "file" {
    source      = "guest/"
    destination = "/tmp/cks-template"
  }

  provisioner "file" {
    source      = "${var.build_dir}/gpu-assets/"
    destination = "/tmp/cks-template/gpu-assets"
  }

  provisioner "shell" {
    inline = [
      "sudo -n /tmp/cks-template/provision.sh '${var.series}' '${var.apt_snapshot}' '${var.kernel_abi}' '${var.containerd_version}' '${var.runc_version}' '${var.profile}'"
    ]
  }

  provisioner "file" {
    direction   = "download"
    source      = "/tmp/cks-template/packages.tsv"
    destination = "${var.build_dir}/packages.tsv"
  }

  provisioner "file" {
    direction   = "download"
    source      = "/tmp/cks-template/guest-report.txt"
    destination = "${var.build_dir}/guest-report.txt"
  }
}
