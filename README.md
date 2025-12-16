# Redis Cluster для Kubernetes

Helm-чарт для развёртывания Redis Cluster в Kubernetes с хранением данных в памяти.

## Описание

Данный чарт разворачивает Redis Cluster без использования постоянных томов (PVC). Все данные хранятся в оперативной памяти подов и теряются при их перезапуске. Такая конфигурация подходит для использования Redis в качестве кеша или хранилища сессий.

## Основные характеристики

- Данные хранятся в RAM (emptyDir с medium: Memory)
- Автоматическая инициализация и восстановление кластера
- Настраиваемое количество мастер-нод
- Каждая мастер-нода имеет одну реплику
- Anti-affinity правила для распределения подов по нодам
- Автоматическая балансировка реплик при сбоях

## Архитектура

Кластер состоит из N мастер-нод и N реплик (всего 2N подов). Каждый под использует:
- emptyDir (memory) для данных Redis
- emptyDir (memory) для конфигурации кластера (nodes.conf)
- ConfigMap для базовой конфигурации Redis

Cluster Manager непрерывно мониторит состояние кластера и выполняет восстановление при необходимости.

## Требования

- Kubernetes 1.19+
- Helm 3.0+
- Собранный Docker-образ с встроенными скриптами (см. раздел "Сборка образа")

## Сборка образа

Скрипты управления кластером встроены в Docker-образ согласно требованиям безопасности.

```bash
# Переход в директорию с Dockerfile
cd docker/

# Для Minikube
eval $(minikube docker-env)
docker build -t redis-cluster:7.2.12 .

# Для внешнего registry
docker build -t your-registry/redis-cluster:7.2.12 .
docker push your-registry/redis-cluster:7.2.12
```

Структура образа:
- `/usr/local/bin/entrypoint.sh` - инициализация конфигурации и запуск Redis
- `/usr/local/bin/cluster-manager.sh` - мониторинг и восстановление кластера
- `/usr/local/bin/create-cluster.sh` - создание нового кластера

## Установка

### Базовая установка

```bash
helm install redis ./redis-cluster \
  --set redis.image.repository=redis-cluster \
  --set redis.image.tag=7.2.12 \
  -n redis-cluster --create-namespace
```

### Параметры конфигурации

| Параметр | Описание | Значение по умолчанию |
|----------|----------|----------------------|
| `cluster.masters` | Количество мастер-нод | `3` |
| `redis.memory` | Лимит памяти для Redis (maxmemory) | `512mb` |
| `redis.maxmemoryPolicy` | Политика вытеснения данных | `allkeys-lru` |
| `redis.port` | Порт Redis | `6379` |
| `redis.clusterNodeTimeout` | Таймаут ноды кластера (мс) | `5000` |
| `resources.limits.memory` | Лимит памяти контейнера | `512Mi` |
| `resources.limits.cpu` | Лимит CPU | `1000m` |
| `storage.useMemory` | Использовать память для emptyDir | `true` |
| `storage.sizeLimit` | Размер emptyDir | `512Mi` |

### Примеры конфигураций

Кластер с 4 мастерами (8 подов):
```bash
helm install redis ./redis-cluster \
  --set cluster.masters=4 \
  --set redis.image.repository=redis-cluster \
  --set redis.image.tag=7.2.12 \
  -n redis-cluster --create-namespace
```

Кластер с увеличенной памятью:
```bash
helm install redis ./redis-cluster \
  --set redis.memory=1024mb \
  --set resources.limits.memory=1Gi \
  --set storage.sizeLimit=1Gi \
  --set redis.image.repository=redis-cluster \
  --set redis.image.tag=7.2.12 \
  -n redis-cluster --create-namespace
```

## Проверка состояния

```bash
# Статус подов
kubectl get pods -n redis-cluster

# Информация о кластере
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- redis-cli cluster info

# Список нод и их роли
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- redis-cli cluster nodes

# Логи cluster manager
kubectl logs -f deployment/redis-redis-cluster-manager -n redis-cluster
```

## Подключение к кластеру

Из другого пода в том же namespace:
```bash
redis-cli -h redis-redis-cluster.redis-cluster.svc.cluster.local -p 6379 -c
```

Через port-forward с локальной машины:
```bash
kubectl port-forward svc/redis-redis-cluster 6379:6379 -n redis-cluster
redis-cli -p 6379 -c
```

## Тестирование

```bash
# Запись данных
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- \
  redis-cli -c set testkey "testvalue"

# Чтение данных
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- \
  redis-cli -c get testkey

# Определение слота ключа
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- \
  redis-cli -c cluster keyslot testkey
```

## Масштабирование

```bash
# Изменение количества мастеров
helm upgrade redis ./redis-cluster \
  --set cluster.masters=5 \
  --reuse-values \
  -n redis-cluster
```

После масштабирования кластер будет автоматически пересоздан с новой конфигурацией.

## Мониторинг

```bash
# Статус кластера
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- \
  redis-cli cluster info

# Использование памяти
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- \
  redis-cli info memory

# Статистика операций
kubectl exec -it redis-redis-cluster-0 -n redis-cluster -- \
  redis-cli info stats
```

## Восстановление при сбоях

Cluster Manager автоматически обрабатывает следующие ситуации:

1. **Сбой одной ноды**: выполняется автоматический failover, реплика становится мастером
2. **Потеря кворума**: кластер пересоздаётся с нуля (данные теряются)
3. **Появление новых нод**: автоматически добавляются в кластер
4. **Дисбаланс реплик**: автоматически перераспределяются между мастерами

Типы восстановления:
- **Graceful recovery**: при сохранении покрытия слотов (данные сохраняются)
- **Full recreate**: при потере покрытия слотов (данные теряются)

## Особенности реализации

### Соответствие требованиям безопасности

Данная реализация соответствует следующим ограничениям:

- Отсутствуют init-контейнеры
- ConfigMap содержит только конфигурационные файлы, без исполняемых скриптов
- Манифесты используют только поле `args`, поле `command` не используется
- Исполняемые скрипты встроены в Docker-образ

Проверка:
```bash
# Проверка отсутствия init-контейнеров
kubectl get pod redis-redis-cluster-0 -n redis-cluster -o jsonpath='{.spec.initContainers}'

# Проверка использования args вместо command
kubectl get pod redis-redis-cluster-0 -n redis-cluster -o json | \
  jq '.spec.containers[0] | {command, args}'

# Проверка содержимого ConfigMap
kubectl get configmap redis-redis-cluster-config -n redis-cluster -o yaml
```

### Хранение данных

| Тип данных | Расположение | Персистентность |
|------------|--------------|-----------------|
| Конфигурация Redis (redis.conf) | ConfigMap | Да |
| Топология кластера (nodes.conf) | emptyDir (memory) | Нет |
| Данные Redis | emptyDir (memory) | Нет |
| Скрипты управления | Docker-образ | Да |

### Распределение слотов

Redis Cluster делит пространство ключей на 16384 слота. При инициализации слоты равномерно распределяются между мастер-нодами:

- 3 мастера: ~5461 слот на мастер
- 4 мастера: 4096 слотов на мастер
- 5 мастеров: ~3277 слотов на мастер

## Сценарии использования

Данная конфигурация подходит для:

- Кеширование данных приложений
- Хранение сессий пользователей
- Rate limiting
- Pub/Sub обмен сообщениями
- Временные данные аналитики

Не подходит для:

- Хранение критичных данных, требующих персистентности
- Данные, требующие долговременного хранения
- Сценарии с необходимостью восстановления после полного отказа кластера

## Удаление

```bash
# Удаление релиза
helm uninstall redis -n redis-cluster

# Проверка удаления ресурсов
kubectl get all -n redis-cluster
```

## Структура проекта

```
.
├── docker/                      # Docker-образ со скриптами
│   ├── Dockerfile
│   ├── Makefile
│   └── scripts/
│       ├── entrypoint.sh
│       ├── cluster-manager.sh
│       └── create-cluster.sh
├── redis-cluster/              # Helm-чарт
│   ├── Chart.yaml
│   ├── values.yaml
│   └── templates/
│       ├── configmap.yaml      # Только redis.conf
│       ├── statefulset.yaml
│       ├── cluster-manager-deployment.yaml
│       ├── service.yaml
│       └── service-headless.yaml
└── Makefile                    # Вспомогательные команды
```

## Известные ограничения

- Все данные теряются при перезапуске подов
- При потере кворума (большинства мастер-нод) кластер пересоздаётся с потерей данных
- Масштабирование требует полного пересоздания кластера
- Нет поддержки Redis persistence (RDB/AOF отключены)

## Лицензия

MIT
