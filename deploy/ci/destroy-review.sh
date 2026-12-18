#!/bin/bash
# Script to destroy a review environment for Miniflux

set -euoE pipefail

# Передаем номер строки ($LINENO) в функцию при возникновении ошибки
trap ' echo "Ошибка в строке $LINENO"; exit 1' ERR
# Проверка наличия параметров <id> <tag>
if [ $# -lt 1  ]; then
    echo "Предайте в парметре id"
    exit 1
fi

# Проверим что id является числом
if ! [[ $1 =~ ^[0-9]+$ ]]; then
    echo "Ошибка: id должен быть числом"
    exit 1
fi

# Основные переменные
MR_ID=$1
#------------------Настройка переменных------------------
# Путь к приватному ключу для SSH
KEY_AUTH="${HOME}/.ssh/runner_ed25519"
# Логин на сервере для SSH
USER_SERV="fill"
# адреса серверов
IP_ADDRESS_PROXY="10.10.0.150"
IP_ADDRESS_REVIEW="10.10.0.151"
IP_ADDRESS_DB="10.10.0.152"
# Путь к директории окружения на удаленном сервере
TARGET_DIR="/srv/review/mr-${MR_ID}"
ENV_FILE="${TARGET_DIR}/.env"
DB_USER="review_mr_${MR_ID}"
DB_NAME="review_mr_${MR_ID}"
# адрес бастиона
IP_ADDRESS="91.122.220.136"
IP_ADDRESS_DASH="${IP_ADDRESS//./-}"
DOMAIN="mr-${MR_ID}.${IP_ADDRESS_DASH}.nip.io"
VERSION_POSTGRES="18"

# Удаляем конфиг nginx на сервере proxy
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_PROXY}" "sudo rm -f /etc/nginx/conf.d/mr-${MR_ID}.conf && sudo nginx -t && sudo nginx -s reload"
# Удаляем сертификат на сервере proxy
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_PROXY}" "if sudo test -d /root/.acme.sh/${DOMAIN}_ecc; then sudo /root/.acme.sh/acme.sh --remove -d ${DOMAIN} --ecc; fi"
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_PROXY}" "sudo rm -rf /root/.acme.sh/${DOMAIN}_ecc /etc/acme/${DOMAIN}_ecc"
#Останавливаем docker-compose на удаленном сервере
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "if [ -f '${TARGET_DIR}/docker-compose.yaml' ]; then cd '${TARGET_DIR}' && docker compose down --remove-orphans; fi"
                                                              
#--------------------------------------------УДАЛЕНИЕ РОЛИ И БД--------------------------------------------
# Удаляем роль, БД и проверяем что БД и роль удалены на сервере БД
ssh -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_DB}" "bash -s" << EOF
set -e
cd /tmp
# 1. Удаляем правило из pg_hba.conf и перечитываем конфигурацию (сначала закрываем доступ извне)
PG_HBA=\$(ls /etc/postgresql/${VERSION_POSTGRES}/main/pg_hba.conf | head -n 1)

if sudo grep -qE "^host[[:space:]]+${DB_NAME}[[:space:]]+${DB_USER}[[:space:]]+" "\${PG_HBA}"; then
    echo "Удаляем правило для ${DB_NAME} и ${DB_USER} из \${PG_HBA}..."
    sudo sed -i -E "/^host[[:space:]]+${DB_NAME}[[:space:]]+${DB_USER}[[:space:]]+/d" "\${PG_HBA}"
    
    echo "Перечитываем конфигурацию PostgreSQL..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "SELECT pg_reload_conf();" > /dev/null
else
    echo "Правило для ${DB_NAME} не найдено в \${PG_HBA}."
fi

# 2. Завершаем активные сессии и удаляем БД, если она существует
DB_EXISTS=\$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname = '${DB_NAME}'")
if [ "\${DB_EXISTS}" = "1" ]; then
    echo "Завершаем активные подключения к базе ${DB_NAME}..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${DB_NAME}' AND pid <> pg_backend_pid();" > /dev/null

    echo "Удаляем базу данных ${DB_NAME}..."
    sudo -u postgres dropdb "${DB_NAME}"
else
    echo "База данных ${DB_NAME} не существует."
fi

# 3. Удаляем зависимости (владение объектами и привилегии) и саму роль, если она существует
ROLE_EXISTS=\$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = '${DB_USER}'")
if [ "\${ROLE_EXISTS}" = "1" ]; then
    echo "Завершаем активные сессии роли ${DB_USER}..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE usename = '${DB_USER}' AND pid <> pg_backend_pid();" > /dev/null

    echo "Удаляем объекты и права, принадлежащие роли ${DB_USER}..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "REASSIGN OWNED BY \"${DB_USER}\" TO postgres; DROP OWNED BY \"${DB_USER}\";"

    echo "Удаляем роль ${DB_USER}..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "DROP ROLE \"${DB_USER}\";"
else
    echo "Роль ${DB_USER} не существует."
fi

# 4. Финальная проверка, что всё чисто
echo "Проверка удаления..."
DB_CHECK=\$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname = '${DB_NAME}'")
ROLE_CHECK=\$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = '${DB_USER}'")

if [ -n "\${DB_CHECK}" ] || [ -n "\${ROLE_CHECK}" ]; then
    echo "ОШИБКА: База данных или роль не были удалены!"
    exit 1
fi

echo "Очистка для ${DB_NAME} и ${DB_USER} успешно завершена!"
EOF

# Удаляем директорию окружения на удаленном сервере 
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "if [ -d '${TARGET_DIR}' ]; then sudo rm -rf '${TARGET_DIR}'; fi"

# Проверяем что окружение удалено 
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "CODE=\$(curl -sk -o /dev/null -w '%{http_code}' 'https://${DOMAIN}/'); [ \"\${CODE}\" = '404' ]"
