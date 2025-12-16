# Docker образ Redis Cluster

Образ на основе официального Redis с встроенными скриптами управления кластером.

## Сборка

Из директории docker:
```bash
docker build -t redis-cluster:7.2.12 .
```

Из корневой директории проекта:
```bash
docker build -t redis-cluster:7.2.12 -f docker/Dockerfile docker/
```

Для внешнего registry:
```bash
docker build -t your-registry/redis-cluster:7.2.12 .
docker push your-registry/redis-cluster:7.2.12
```

Для Minikube:
```bash
eval $(minikube docker-env)
docker build -t redis-cluster:7.2.12 .
```

## Структура образа

Базовый образ: `redis:7.2.12-alpine`

Установленные утилиты:
- bash
- coreutils
- bind-tools

Встроенные скрипты:
- `/usr/local/bin/entrypoint.sh` - инициализация конфигурации Redis
- `/usr/local/bin/create-cluster.sh` - создание кластера
- `/usr/local/bin/cluster-manager.sh` - мониторинг и восстановление

ENTRYPOINT: `/bin/sh -c`
CMD: `/usr/local/bin/entrypoint.sh`

## Переменные окружения

### entrypoint.sh
- `REDIS_MAXMEMORY` - лимит памяти (необязательно)
- `REDIS_MAXMEMORY_POLICY` - политика вытеснения (необязательно)

### cluster-manager.sh
- `REDIS_CLUSTER_REPLICAS` - общее количество подов (по умолчанию: 6)
- `REDIS_CLUSTER_MASTERS` - количество мастер-нод (по умолчанию: 3)
- `REDIS_PORT` - порт Redis (по умолчанию: 6379)
- `REDIS_FIRST_NODE` - hostname первой ноды
- `REDIS_CLUSTER_NODES` - список всех нод через пробел
- `REDIS_CHECK_INTERVAL` - интервал проверки в секундах (по умолчанию: 30)
- `REDIS_INIT_TIMEOUT` - таймаут инициализации в секундах (по умолчанию: 300)

### create-cluster.sh
Использует те же переменные что и cluster-manager.sh

## Использование в Kubernetes

Конфигурация в values.yaml:
```yaml
redis:
  image:
    repository: redis-cluster  # или your-registry/redis-cluster
    tag: "7.2.12"
    pullPolicy: IfNotPresent   # или Never для локальных образов
```

Helm-чарт автоматически настраивает все необходимые переменные окружения через манифесты.

## Автоматизация

Доступен Makefile для упрощения сборки:

```bash
# Сборка
make build

# Сборка и публикация
REGISTRY=your-registry make push

# Локальная сборка и тегирование
make local
```
