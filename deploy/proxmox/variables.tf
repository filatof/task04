variable "virtual_environment_endpoint" {
  type        = string
  description = "The endpoint for the Proxmox Virtual Environment API (example: https://host:port)"
}

variable "virtual_environment_api_token" {
  type        = string
  description = "The api roken the Proxmox Virtual Environment API (example: root@pam!for-terraform-provider=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx)"
}

variable "ssh_public_key" {
  type        = string
  description = "SSH Puclic key for VMs (example: ssh-rsa ...)"
}

variable "gateway_ip" {
  type = string
  default = "10.10.0.1/24"
}

variable "homelab_servers" {
  description = "Homelab servers to be created in Proxmox"
  type = map(object({
    ip = string
    vm_id = number
  }))
}

variable "user_name" {
  type = string
}

variable "user_passwd" {
  type = string
}