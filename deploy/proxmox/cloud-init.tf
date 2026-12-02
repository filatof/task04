resource "proxmox_virtual_environment_file" "user_data_cloud_config" {
  content_type = "snippets"
  datastore_id = "local"
  node_name    = "pve"
  for_each     = var.homelab_servers

  source_raw {
    data = <<-EOF
    #cloud-config
    hostname: ${each.key}
    timezone: Europe/Moscow
    package_update: true
    packages:
      - qemu-guest-agent
      - net-tools
      - curl
    %{if each.key == "proxy01"}
      - nginx
    %{endif}
    %{if each.key == "db01"}
      - postgresql
      - postgresql-contrib
    %{endif}

    write_files:
      - path: /etc/hosts
        append: true
        content: |
          # Homelab local nodes
    %{for name, cfg in var.homelab_servers}
          ${cfg.ip} ${name}
    %{endfor}

    runcmd:
      - systemctl enable --now qemu-guest-agent
    %{if each.key == "proxy01"}
      - systemctl enable --now nginx
    %{endif}
    %{if each.key == "db01"}
      - systemctl enable --now postgresql
    %{endif}
    %{if contains(["review01", "runner01"], each.key)}
      - curl -fsSL https://get.docker.com | sh
      - systemctl enable --now docker
    %{endif}
      - echo "done" > /tmp/cloud-config.done
    EOF

    file_name = "user-data-cloud-config-${each.key}.yaml"
  }
}