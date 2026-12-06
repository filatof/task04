# В mr-10X лежат .env файлы для каждого окружения. Настройте их
# Для сборки образа используй команду
SHA=$(git rev-parse HEAD)
docker build --build-arg COMMIT=$SHA --build-arg VERSION=$(git describe --tags --always) -t miniflux:$SHA .

# Для проверки версии образа 
docker run --rm miniflux:$SHA -info