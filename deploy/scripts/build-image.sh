#!/bin/bash
set -euo pipefail

# Логин на сервере для SSH
USER_SERV="fill"
# Адрес сервера
IP_ADDRESS_REVIEW="10.10.0.151"

REPO="${REPO_DIR:-$HOME/task04}"
export DOCKER_HOST="ssh://$USER_SERV@$IP_ADDRESS_REVIEW"

# Получаем полные SHA двух последних коммитов 
COMMITS=($(git -C "$REPO" rev-list -n 2 "${1:-HEAD}"))
BUILT_TAGS=()

for SHA in "${COMMITS[@]}"; do
  TAG="miniflux:$SHA"
  VERSION=$(git -C "$REPO" describe --tags --always "$SHA")

  # Проверяем, есть ли уже такой образ 
  if docker image inspect "$TAG" >/dev/null 2>&1; then
    echo "Образ $TAG уже существует, пропускаем сборку." >&2
  else
    echo "Собираем $TAG (версия: $VERSION)..." >&2
    git -C "$REPO" archive "$SHA" | docker build \
      --build-arg COMMIT="$SHA" \
      --build-arg VERSION="$VERSION" \
      -t "$TAG" - >&2
    echo "Образ $TAG успешно собран." >&2
  fi

  BUILT_TAGS+=("$SHA")
done

# Возвращаем собранные теги в stdout 
printf "%s\n" "${BUILT_TAGS[@]}"