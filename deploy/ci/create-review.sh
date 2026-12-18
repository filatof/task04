#!/bin/bash
# Script to create a new review environment for Miniflux

set -euoE pipefail
# функция для отката изменений в случае ошибки
rollback() {
    local exit_code=$?
    local line_no=$1
    echo "Ошибка в строке $line_no (код выхода: $exit_code)"

    if [[ "${NEW:-0}" -eq 1 ]]; then
        echo "NEW=1: запускаем откат установленных компонентов..."
        set +e
        bash "${SCRIPT_DIR}/destroy-review.sh" "$MR_ID";
        echo "Откат завершен."
    else
        echo "NEW=$NEW: откат не требуется."
    fi

    exit "$exit_code"
}
# Передаем номер строки ($LINENO) в функцию при возникновении ошибки
trap 'rollback $LINENO' ERR
# Проверка наличия параметров <id> <tag>
if [ $# -lt 2  ]; then
    echo "Предайте в парметре id и tag"
    exit 1
fi

# Проверим что id является числом
if ! [[ $1 =~ ^[0-9]+$ ]]; then
    echo "Ошибка: id должен быть числом"
    exit 1
fi

# Проверим что tag является хешем
if ! [[ $2 =~ ^[0-9a-f]{40}$ ]]; then
    echo "Ошибка: tag должен быть хешем"
    exit 1
fi
# Основные переменные
MR_ID=$1
IMAGE_TAG=$2
# NEW=1  # Флаг для отката изменений в случае ошибки

#------------------Настройка переменных------------------
# Путь к приватному ключу для SSH
KEY_AUTH="${HOME}/.ssh/runner_ed25519"
# Путь к директории окружения на удаленном сервере
TARGET_DIR="/srv/review/mr-${MR_ID}"
ENV_FILE="${TARGET_DIR}/.env"
# адрес бастиона
IP_ADDRESS="91.122.220.136"
IP_ADDRESS_DASH="${IP_ADDRESS//./-}"
# адреса серверов
IP_ADDRESS_PROXY="10.10.0.150"
IP_ADDRESS_REVIEW="10.10.0.151"
IP_ADDRESS_DB="10.10.0.152"
# Логин и пароль для админки Miniflux
ADMIN_USERNAME="admin"
ADMIN_PASSWORD="${REVIEW_ADMIN_PASSWORD:?'Please set REVIEW_ADMIN_PASSWORD'}"
# Логин на сервере для SSH
USER_SERV="fill"
# Параметры для подключения к БД
DB_USER="review_mr_${MR_ID}"
DB_NAME="review_mr_${MR_ID}"
DB_PASS=""  # будет сгенерирован ниже
# Порт для приложения, формируемый на основе MR_ID (например, 10101 для MR_ID=101)
APP_PORT=$((10000 + MR_ID)) 
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Версия postgers
VERSION_POSTGRES="18"


# Проверим существует ли окружение на удаленном сервере
NEW=0
rc=0
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "test -f '${ENV_FILE}'" || rc=$?
case $rc in
  0) NEW=0 ;; # файл существует, окружение уже создано
  1) NEW=1 ;; # файл не существует, создаем новое окружение
  *) echo "ssh до review01 не прошёл (код $rc)"; exit 1 ;;
esac
# EXISTING_ENV=$(ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "cat '${ENV_FILE}' 2>/dev/null")

if [ "${NEW:-1}" -eq 0 ]; then
    echo "Окружение для MR_ID=${MR_ID} уже существует. Загружаем переменные из ${ENV_FILE}..."
    EXISTING_ENV=$(ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "cat '${ENV_FILE}' 2>/dev/null")
    # Загружаем только DB_PASS из существующего .env, остальные переменные будут перезаписаны
    DB_PASS=$(echo "${EXISTING_ENV}" | grep -E '^DB_PASS=' | cut -d'=' -f2- | tr -d '"')
else
    echo "Окружение не найдено. Создаем новый файл ${ENV_FILE}..."  
    # Подготавливаем новый пароль для БД
    DB_PASS="$(openssl rand -hex 16)"
fi
 
# Формируем содержимое .env локально
EXISTING_ENV=$(cat << EOF
COMPOSE_PROJECT_NAME="review-mr-${MR_ID}"
BASE_URL="https://mr-${MR_ID}.${IP_ADDRESS_DASH}.nip.io"
DATABASE_URL="postgres://${DB_USER}:${DB_PASS}@${IP_ADDRESS_DB}/${DB_NAME}?sslmode=disable"
ADMIN_USERNAME=${ADMIN_USERNAME}
ADMIN_PASSWORD=${ADMIN_PASSWORD}
HOST=${IP_ADDRESS_REVIEW}
APP_PORT=${APP_PORT}
IMAGE_TAG=${IMAGE_TAG}
DB_USER="review_mr_${MR_ID}"
DB_NAME="review_mr_${MR_ID}"
DB_PASS="${DB_PASS}"
EOF
    )
# Создаем директорию и записываем .env на удаленный сервер
ssh -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "sudo install -d -o ${USER_SERV} -g ${USER_SERV} '${TARGET_DIR}' && cat > '${ENV_FILE}'" <<< "${EXISTING_ENV}"
# # Загружаем переменные из EXISTING_ENV в текущий локальный скрипт
# set -a
# source <(printf '%s\n' "${EXISTING_ENV}")
# set +a

#--------------------------------------------СОЗДАНИЕ РОЛИ И БД--------------------------------------------
# Настраиваем роль, БД и проверяем подключение на сервере БД
ssh -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_DB}" "bash -s" << EOF
set -e
cd /tmp
# 1. Проверяем и создаем роль, если её нет
ROLE_EXISTS=\$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = '${DB_USER}'")
if [ "\${ROLE_EXISTS}" != "1" ]; then
    echo "Создаем роль ${DB_USER}..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "CREATE ROLE \"${DB_USER}\" LOGIN PASSWORD '${DB_PASS}';"
else
    echo "Роль ${DB_USER} уже существует."
fi

# 2. Проверяем и создаем БД, если её нет
DB_EXISTS=\$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname = '${DB_NAME}'")
if [ "\${DB_EXISTS}" != "1" ]; then
    echo "Создаем базу данных ${DB_NAME}..."
    sudo -u postgres createdb -O "${DB_USER}" "${DB_NAME}"
    
    echo "Применяем ограничения доступа (REVOKE FROM PUBLIC) для ${DB_NAME}..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "REVOKE CONNECT ON DATABASE \"${DB_NAME}\" FROM PUBLIC;"
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "REVOKE TEMP ON DATABASE \"${DB_NAME}\" FROM PUBLIC;"
else
    echo "База данных ${DB_NAME} уже существует."
fi

# 3. Проверяем наличие правила в pg_hba.conf и добавляем при необходимости
PG_HBA=\$(ls /etc/postgresql/${VERSION_POSTGRES}/main/pg_hba.conf | head -n 1)
HBA_RULE="host    ${DB_NAME}    ${DB_USER}    ${IP_ADDRESS_REVIEW}/32    scram-sha-256"

if ! sudo grep -qE "^host[[:space:]]+${DB_NAME}[[:space:]]+${DB_USER}[[:space:]]+" "\${PG_HBA}"; then
    echo "Добавляем правило в \${PG_HBA}..."
    sudo sed -i "0,/^host/s||\${HBA_RULE}\n&|" "\${PG_HBA}"
    
    echo "Перечитываем конфигурацию PostgreSQL..."
    sudo -u postgres psql -v ON_ERROR_STOP=1 -c "SELECT pg_reload_conf();" > /dev/null
else
    echo "Правило для ${DB_NAME} уже существует в \${PG_HBA}."
fi

# 4. Проверяем права доступа (datacl) и изоляцию от других review-баз
echo "Текущие права доступа (datacl) для review-баз:"
sudo -u postgres psql -c "SELECT datname, datacl FROM pg_database WHERE datname LIKE 'review%';"

OTHER_DBS=\$(sudo -u postgres psql -tAc "SELECT datname FROM pg_database WHERE datname LIKE 'review%' AND datname != '${DB_NAME}';")
for OTHER_DB in \${OTHER_DBS}; do
    CAN_CONNECT=\$(sudo -u postgres psql -tAc "SELECT has_database_privilege('${DB_USER}', '\${OTHER_DB}', 'CONNECT');")
    if [ "\${CAN_CONNECT}" = "t" ]; then
        echo "ОШИБКА БЕЗОПАСНОСТИ: Пользователь ${DB_USER} имеет доступ к чужой базе \${OTHER_DB}!"
        exit 1
    fi
done
echo "Проверка изоляции пройдена: доступ к чужим базам закрыт."

# 5. Проверяем подключение от имени нового пользователя (по localhost и по IP)
echo "Проверяем подключение пользователя ${DB_USER} к базе ${DB_NAME}..."
PGPASSWORD="${DB_PASS}" psql -h 127.0.0.1 -U "${DB_USER}" -d "${DB_NAME}" -c "SELECT 1;" > /dev/null
echo "Подключение к БД успешно!"
EOF

#-----------------------------------docker-compose up-----------------------------------
# вытаскиваем директорию к docker-compose.yaml на удаленный сервер
COMPOSE_SRC="${SCRIPT_DIR}/../ci/docker-compose.yaml"
# передаем docker-compose.yaml на удаленный сервер
ssh -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "cat > '${TARGET_DIR}/docker-compose.yaml'" < "${COMPOSE_SRC}"
# Проверяем что образ registry.gitlab.com/filatof/task04:${IMAGE_TAG:?"Please set IMAGE_TAG in .env file"} существует на review01
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}"  "docker pull registry.gitlab.com/filatof/task04:${IMAGE_TAG} || { echo 'registry.gitlab.com/filatof/task04:${IMAGE_TAG}' отсутствует на review01; false; }"
# Запускаем docker-compose up на удаленном сервере
ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_REVIEW}" "cd ${TARGET_DIR} && docker compose up -d"

#--------------------------------Настройка Nginx на прокси-----------------------------------
# Формируем конфигурацию Nginx для нового review-приложения
DOMAIN="mr-${MR_ID}.${IP_ADDRESS_DASH}.nip.io"
# функция установки конфигурации Nginx на прокси-сервере
install_nginx_conf() {
    local template="$1" rendered
    rendered="$(mktemp)"
    DOMAIN="${DOMAIN}" APP_PORT="${APP_PORT}" IP_REVIEW="${IP_ADDRESS_REVIEW}" \
        envsubst '${DOMAIN} ${APP_PORT} ${IP_REVIEW}' < "${template}" > "${rendered}"
    ssh -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_PROXY}" \
        "sudo tee /etc/nginx/conf.d/mr-${MR_ID}.conf > /dev/null" < "${rendered}"
    rm -f "${rendered}"
    ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_PROXY}" "sudo nginx -t && sudo nginx -s reload" || {
        ssh -n -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_PROXY}" \
            "sudo rm -f /etc/nginx/conf.d/mr-${MR_ID}.conf"; false
    }
}
# запускаем обслуживвание нового домена на прокси-сервере по http 
install_nginx_conf "${SCRIPT_DIR}/../nginx/templates/review-http.conf.template"
# Выпускаем сертификат для нового домена на прокси-сервере и настраиваем Nginx на https
ssh -i "${KEY_AUTH}" "${USER_SERV}@${IP_ADDRESS_PROXY}" "bash -s" << EOF
set -e
if [ ! -f /etc/acme/${DOMAIN}_ecc/fullchain.cer ]; then
    if ! sudo test -f /root/.acme.sh/${DOMAIN}_ecc/fullchain.cer; then
        sudo /root/.acme.sh/acme.sh --issue -d ${DOMAIN} -w /var/www/acme --keylength ec-384
    fi
    sudo mkdir -p "/etc/acme/${DOMAIN}_ecc"
    sudo /root/.acme.sh/acme.sh --install-cert -d ${DOMAIN} --ecc \
        --fullchain-file /etc/acme/${DOMAIN}_ecc/fullchain.cer \
        --key-file /etc/acme/${DOMAIN}_ecc/${DOMAIN}.key \
        --reloadcmd "nginx -s reload"
else
    echo "Сертификат для ${DOMAIN} уже установлен."
fi
EOF
# Запускаем nginx с новым сертификатом на прокси-сервере
install_nginx_conf "${SCRIPT_DIR}/../nginx/templates/review.conf.template"
# Проверка доступности нового review-приложения по https 
echo "Ждём /readiness..."
for i in $(seq 1 30); do
    curl -fsS "https://${DOMAIN}/readiness" > /dev/null 2>&1 && break
    sleep 2
done
curl -fsS "https://${DOMAIN}/readiness" > /dev/null || { echo "ОШИБКА: readiness не отвечает"; false; }

ACTUAL_COMMIT=$(curl -fsS "https://${DOMAIN}/version" | grep -oE '"commit":"[0-9a-f]+"' | cut -d'"' -f4)
if [ "${ACTUAL_COMMIT}" != "${IMAGE_TAG}" ]; then
    echo "ОШИБКА: /version=${ACTUAL_COMMIT}, ожидался ${IMAGE_TAG}"
    false
fi
echo "OK: https://${DOMAIN} — commit ${ACTUAL_COMMIT}"