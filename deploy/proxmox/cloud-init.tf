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
        - git
      %{if each.key == "proxy01"}
        - nginx
      %{endif}
      %{if each.key == "db01"}
        - postgresql-common
      %{endif}

      write_files:
        - path: /home/${var.user_name}/.ssh/authorized_keys
          owner: ${var.user_name}:${var.user_name}
          permissions: '0600'
          defer: true
          content: |
            %{for key in var.ssh_public_keys}
            ${key}
            %{endfor}
        - path: /etc/hosts
          append: true
          content: |
            # Homelab local nodes
            %{for name, cfg in var.homelab_servers}
            ${cfg.ip} ${name}
            %{endfor}
      %{ if each.key == "runner01" }
        - path: /home/${var.user_name}/.ssh/runner_ed25519
          owner: ${var.user_name}:${var.user_name}
          permissions: '0600'
          defer: true
          content: |
            ${indent(6, var.runner_ssh_private_key)}
        - path: /home/${var.user_name}/.ssh/config
          owner: ${var.user_name}:${var.user_name}
          permissions: '0600'
          defer: true
          content: |
            Host 10.10.0.* proxy01 review01 db01 runner01
            StrictHostKeyChecking accept-new
            User ${var.user_name}
            IdentityFile ~/.ssh/runner_ed25519
      %{endif}
      #---------------для proxy01 дефолтные настройки сервера ----------------------
      %{if each.key == "proxy01"}
        - path: /etc/nginx/conf.d/00-default.conf
          defer: true
          content: |
              server {
                        listen 80 default_server;
                        server_name _;
                        return 404;
                    }

              server {
                        listen 443 ssl default_server;
                        server_name _;
                        
                        ssl_certificate /etc/nginx/default.crt;  
                        ssl_certificate_key /etc/nginx/default.key;

                        return 404;
                    }
      %{endif}
           
      runcmd:
        - systemctl enable --now qemu-guest-agent
      #--------------Настройка прокси-сервера--------------------
      %{if each.key == "proxy01"}
        - systemctl enable --now nginx
        - curl https://get.acme.sh | HOME=/root sh -s email=${var.mail}
        - rm -f /etc/nginx/sites-enabled/default
        - /root/.acme.sh/acme.sh --set-default-ca --server letsencrypt
        - mkdir -p /var/www/acme
        - openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 -days 3650 -keyout /etc/nginx/default.key -out /etc/nginx/default.crt -subj "/CN=invalid"
        - systemctl restart nginx
      %{endif}
      #--------------Настройка базы данных--------------------
      %{if each.key == "db01"}
        - /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y
        - DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql-${var.version_postgres}
        - sed -i "s/^#*listen_addresses.*/listen_addresses = '*'/" /etc/postgresql/${var.version_postgres}/main/postgresql.conf
        - systemctl enable --now postgresql
        - systemctl restart postgresql
      %{endif}
      #--------------Настройка докера--------------------
      %{if contains(["review01", "runner01"], each.key)}
        - curl -fsSL https://get.docker.com | sh
        - systemctl enable --now docker
      %{endif}
      #--------------Настройка review01--------------------
      %{if each.key == "review01"}
        - usermod -aG docker ${var.user_name}
        - DEBIAN_FRONTEND=noninteractive apt-get install -y iptables-persistent
        - iptables -I DOCKER-USER 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        - iptables -I DOCKER-USER 2 -p tcp -m conntrack --ctorigdstport 10000:10999 ! -s ${var.homelab_servers["proxy01"].ip} -j DROP
        - netfilter-persistent save
      %{endif}
      #---------------Насттройка runner01----------------
      %{if each.key == "runner01"}
        -  sudo -u ${var.user_name} git clone https://github.com/filatof/task04.git /home/${var.user_name}/task04
      %{endif}
 
        - echo "done" > /tmp/cloud-config.done
    EOF

    file_name = "user-data-cloud-config-${each.key}.yaml"
  }
}
