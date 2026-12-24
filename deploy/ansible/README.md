# Review-окружения через Ansible

Плейбук `review.yaml` создаёт и удаляет отдельное окружение Miniflux для каждого Merge Request. Обычно его запускает GitLab CI, но можно запустить и вручную.

| Хост | Что создаётся для MR с номером `<id>` |
|---|---|
| db01 | роль и база `review_mr_<id>`, правило в `pg_hba.conf` |
| review01 | каталог `/srv/review/mr-<id>` и контейнер на порту `10000 + <id>` |
| proxy01 | конфиг nginx и сертификат Let's Encrypt |

Адрес окружения: `https://mr-<id>.<внешний IP через дефисы>.nip.io`.

## Что должно быть готово

- ВМ proxy01, review01 и db01 (описаны в `deploy/proxmox`). Пользователь `fill` входит на них по SSH-ключу, `sudo` работает без пароля.
- На db01 установлен PostgreSQL 18, на review01 — Docker с Compose, на proxy01 — nginx.
- На review01 под пользователем `fill` выполнен `docker login` в Registry проекта (достаточно токена с правом на чтение).
- Порты 80 и 443 внешнего IP проброшены на proxy01.
- Номер MR не больше 999: файрвол на review01 рассчитан на порты 10000–10999.

## Настройка под свой стенд

1. **Адреса ВМ** — в `inventory/hosts`.
2. **Переменные** — в `inventory/group_vars/all/vars.yaml`: внешний IP (`ip_address`), пользователь SSH (`ansible_user`), логин администратора Miniflux (`admin_username`).
3. **Значения, которые пока заданы прямо в файлах:**
   - образ в Registry — `files/docker-compose.yaml`;
   - пользователь `fill` (владелец файлов) и версия PostgreSQL в пути к `pg_hba.conf` — `review.yaml`.
4. **Секреты** — в `inventory/group_vars/all/vault.yaml`. Файл зашифрован, поэтому без пароля от него создайте свой:

   ```bash
   rm inventory/group_vars/all/vault.yaml
   ansible-vault create inventory/group_vars/all/vault.yaml
   ```

   Ansible возьмёт пароль vault из `~/.vault_pass_task04`, этот файл нужно создать заранее. В `vault.yaml` должны быть две переменные:

   ```yaml
   vault_postgres_password: "<длинная случайная строка>"
   vault_miniflux_admin_password: "<пароль администратора Miniflux>"
   ```

   `vault_postgres_password` — не сам пароль базы, а секрет, из которого вычисляется свой пароль для каждого окружения. Сгенерировать его можно командой `openssl rand -hex 32`. После смены секрета каждое действующее окружение нужно развернуть заново.

## Переменные GitLab CI

Settings → CI/CD → Variables. У всех трёх тип **File**, флаг **Protected** снят, иначе в ветках MR переменные не будут видны.

| Переменная | Значение |
|---|---|
| `ANSIBLE_VAULT_PASSWORD_FILE` | пароль от `vault.yaml` (сам пароль, не путь к файлу) |
| `SSH_PRIVATE_KEY` | закрытый SSH-ключ для входа на ВМ, с переводом строки в конце |
| `SSH_KNOWN_HOSTS` | ключи хостов ВМ: вывод `ssh-keyscan 10.10.0.150 10.10.0.151 10.10.0.152` |

`ANSIBLE_PRIVATE_KEY_FILE` в настройках GitLab создавать не нужно: она задана в `.gitlab-ci.yml`, а переменная из настроек её перекроет.

В CI плейбук запускают две job:

- `deploy_review` — создаёт или обновляет окружение при каждом пайплайне MR;
- `stop_review_app` — удаляет окружение: по кнопке Stop, при закрытии MR или через 3 дня. Плейбук она берёт из `main`.

## Запуск вручную

Нужен `ansible-core` 2.22.1 (Python 3.13 или новее). Команды выполняются из `deploy/ansible`, иначе Ansible не найдёт `ansible.cfg`. SSH-ключ по умолчанию — `~/.ssh/id_ed25519`.

```bash
cd deploy/ansible
ansible-galaxy collection install -r requirements.yml

# создать или обновить окружение
ansible-playbook review.yaml -e mr_id=901 -e image_tag=<полный SHA коммита>

# удалить окружение
ansible-playbook review.yaml -e mr_id=901 -e review_state=absent
```

| Параметр | Описание |
|---|---|
| `mr_id` | номер MR, обязателен |
| `image_tag` | тег образа: SHA коммита из 40 символов, обязателен при создании |
| `review_state` | `present` (по умолчанию) — создать, `absent` — удалить |

Образ с таким тегом уже должен быть в Registry, его собирает job `build_app`.

## Проверка

- В конце создания плейбук сам проверяет `/readiness` и сверяет коммит из `/version` с `image_tag`.
- Повторный запуск с теми же параметрами должен дать `changed=0` на всех хостах, и при создании, и при удалении.
- Не создавайте и не удаляйте одно и то же окружение много раз подряд: при удалении стирается и сертификат, а Let's Encrypt ограничивает повторный выпуск для одного домена.
