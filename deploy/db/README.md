# Создать роль
sudo -u postgres psql -c "CREATE ROLE review_mr_101 LOGIN PASSWORD 'changeme';"
sudo -u postgres psql -c "CREATE ROLE review_mr_102 LOGIN PASSWORD 'changeme';"

# Создать базу
sudo -u postgres psql -c "CREATE DATABASE review_mr_101 OWNER review_mr_101;"
sudo -u postgres psql -c "CREATE DATABASE review_mr_102 OWNER review_mr_102;"

# Делаем фикс базы 
sudo -u postgres psql -c "REVOKE CONNECT ON DATABASE review_mr_101 FROM PUBLIC;"
sudo -u postgres psql -c "REVOKE CONNECT ON DATABASE review_mr_102 FROM PUBLIC;"
sudo -u postgres psql -c "REVOKE TEMP ON DATABASE review_mr_101 FROM PUBLIC;"
sudo -u postgres psql -c "REVOKE TEMP ON DATABASE review_mr_102 FROM PUBLIC;"

# Добавить правило в /etc/postgresql/*/main/pg_hba.conf
echo 'host   review_mr_101  review_mr_101    10.10.0.151/32      scram-sha-256' | sudo tee -a /etc/postgresql/*/main/pg_hba.conf > /dev/null
echo 'host   review_mr_102  review_mr_102    10.10.0.151/32      scram-sha-256' | sudo tee -a /etc/postgresql/*/main/pg_hba.conf > /dev/null

# Перечитай pg_hba.conf
sudo -u postgres psql -c 'SELECT pg_reload_conf();'

# Тестируем
psql -h 10.10.0.152 -U review_mr_101 -d review_mr_101 -c 'select 1;' 
psql -h 10.10.0.152 -U review_mr_102 -d review_mr_102 -c 'select 1;'
# Проверка datacl
sudo -u postgres psql -c "SELECT datname, datacl FROM pg_database WHERE datname LIKE 'review%';"
# Проверка подключения к чужой базе
sudo -u postgres psql -c "SELECT has_database_privilege('review_mr_101', 'review_mr_102', 'CONNECT');"
sudo -u postgres psql -c "SELECT has_database_privilege('review_mr_102', 'review_mr_101', 'CONNECT');"

# Удаление базы, удаление владельца и удаление роли
sudo -u postgres psql -c "DROP DATABASE review_mr_101 WITH (FORCE);"
sudo -u postgres psql -c "DROP OWNED BY review_mr_101;"
sudo -u postgres psql -c "DROP ROLE review_mr_101;"

# Удаление строки из pg_hba.conf
sudo sed -i -E '/^host[[:space:]]+review_mr_101[[:space:]]+review_mr_101[[:space:]]+10\.10\.0\.151\/32[[:space:]]+scram-sha-256/d' /etc/postgresql/*/main/pg_hba.conf
# можно удалить проще
sudo sed -i '/review_mr_101/d' /etc/postgresql/*/main/pg_hba.conf

# Перечитать файл pg_hba.conf
sudo -u postgres psql -c 'SELECT pg_reload_conf();'

# Удалить продленее сертификата  
sudo acme.sh --remove -d mr-101.91-122-220-136.nip.io --ecc
sudo rm -rf .acme.sh/mr-101.91-122-220-136.nip.io_ecc/ /etc/acme/mr-101.91-122-220-136.nip.io_ecc/
