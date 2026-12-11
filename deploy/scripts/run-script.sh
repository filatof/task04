#!/bin/bash
set -euo pipefail

# адреса серверов
IP_ADDRESS_RUNNER="10.10.0.153"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Разворачиваем инфраструктуру
cd "${SCRIPT_DIR}/../proxmox"

terraform apply -auto-approve

# Получаем список IP в виде массива 
IPS=($(terraform output -json vm_ip_addresses | jq -r '.[]'))
IPS=("${IPS[@]%%/*}")
SSH_USER="fill" 

for ip in "${IPS[@]}"; do
  ssh-keygen -R "$ip"
  echo "Ожидаем доступность SSH на $ip..." 
  i=0
  until ssh -o ConnectTimeout=3 -o StrictHostKeyChecking=accept-new -q "$SSH_USER@$ip" exit; do
    if (( ++i >= 100 )); then
    echo "Превышен лимит ожидания (100 попыток) для $ip" >&2
    exit 1
  fi
    sleep 3
  done

  echo "Ждем завершения cloud-init на $ip..."
  
  rc=0
  ssh -o StrictHostKeyChecking=no -q "$SSH_USER@$ip" "cloud-init status --wait" >/dev/null || rc=$?
  case $rc in
    0) echo "$ip: cloud-init OK" ;;
    2) echo "$ip: cloud-init завершён с предупреждениями"; ssh -q "$SSH_USER@$ip" "cloud-init status --long";;
    *) echo "$ip: cloud-init упал (код $rc)" >&2; exit 1 ;;
  esac
done

# запускаем сборку образа на runner01
ssh  "${SSH_USER}@${IP_ADDRESS_RUNNER}" "bash -s" << 'EOF'
set -euo pipefail
cd ~/task04/deploy/scripts/
# Обновим репозиторий 
git pull origin main
TAGS=($(bash ./build-image.sh))
if [ "${#TAGS[@]}" -lt 2 ]; then
  echo "Ошибка: ожидалось 2 тега, получено ${#TAGS[@]}" >&2
  exit 1
fi
bash ./create-review.sh 101 "${TAGS[0]}"
bash ./create-review.sh 102 "${TAGS[1]}"
EOF
