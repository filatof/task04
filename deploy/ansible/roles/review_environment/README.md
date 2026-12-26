# Роль review_environment

Создаёт и удаляет окружение Miniflux для одного Merge Request: базу в PostgreSQL, контейнер в Docker Compose, конфиг nginx и сертификат Let's Encrypt. Подготовка стенда и запуск описаны в [README плейбука](../../README.md).

## Как вызывать

У окружения три хоста, поэтому роль вызывают по частям через `tasks_from`. Файл `tasks/main.yml` пустой: вызов роли без `tasks_from` ничего не сделает.

| `tasks_from` | Группа хостов | Что делает |
|---|---|---|
| `validate` | любая | проверяет параметры |
| `db_present`, `db_absent` | `db` | пользователь, база, правило в `pg_hba.conf` |
| `review_present`, `review_absent` | `review` | каталог `/srv/review/mr-<id>` и контейнер |
| `proxy_present`, `proxy_absent` | `proxy` | nginx, сертификат, проверка версии, тестовые ленты |

```yaml
- hosts: db
  become: true
  tasks:
    - ansible.builtin.include_role:
        name: review_environment
        tasks_from: db_present
      when: review_state == "present"
```

Порядок при создании: `db`, `review`, `proxy`. При удалении — обратный. Нужную часть, `*_present` или `*_absent`, выбирает плейбук: `review_environment_state` сама её не переключает, а только проверяется в `validate`.

## Обязательные переменные

В этом проекте все они заданы в `inventory/group_vars/all/vars.yaml`.

| Переменная | Описание |
|---|---|
| `review_environment_id` | номер MR, только цифры |
| `review_environment_image_tag` | тег образа, SHA коммита из 40 символов; при удалении не нужен |
| `review_environment_base_domain` | базовый домен, окружение получит адрес `mr-<id>.<домен>` |
| `review_environment_db_host` | адрес сервера PostgreSQL |
| `review_environment_app_host` | адрес хоста с контейнером |
| `review_environment_db_password` | пароль пользователя базы |
| `review_environment_admin_username` | логин администратора Miniflux |
| `review_environment_admin_password` | пароль администратора Miniflux |

## Переменные со значениями по умолчанию

Заданы в `defaults/main.yml`.

| Переменная | По умолчанию | Описание |
|---|---|---|
| `review_environment_state` | `present` | `present` или `absent` |
| `review_environment_memory_limit` | `256m` | лимит памяти контейнера |
| `review_environment_seed_data` | `true` | загрузить ленты из `files/feeds.opml` |
| `review_environment_base_port` | `10000` | порт контейнера — это значение плюс номер MR |
| `review_environment_acme_directory` | Let's Encrypt | адрес ACME-сервера |

Домен, порт, имя базы и её пользователя роль вычисляет сама в `vars/main.yml`.

## Зависимости

Коллекции `community.docker`, `community.postgresql` и `community.crypto`, версии указаны в `requirements.yml` плейбука.
