#!/bin/bash
# Redis Cluster - Примеры команд

echo "=== Установка Redis Cluster ==="

# 1. Базовая установка (3 мастера, 512Mi памяти)
helm install redis ./redis-cluster

# 2. Установка с 6 мастерами
helm install redis ./redis-cluster --set cluster.masters=6

# 3. Установка с большим объемом памяти
helm install redis ./redis-cluster \
  --set cluster.masters=3 \
  --set redis.memory=2Gi \
  --set resources.limits.memory=2Gi \
  --set storage.sizeLimit=2Gi

# 4. Установка с disk-backed emptyDir вместо памяти
helm install redis ./redis-cluster --set storage.useMemory=false

# 5. Установка в кастомный namespace
kubectl create namespace redis-cache
helm install redis ./redis-cluster -n redis-cache

echo ""
echo "=== Проверка статуса ==="

# Посмотреть поды
kubectl get pods -l app=redis-cluster

# Посмотреть статус Job инициализации
kubectl get job redis-init
kubectl logs -f job/redis-init

# Посмотреть сервисы
kubectl get svc -l app=redis-cluster

# Подробная информация
kubectl describe statefulset redis

echo ""
echo "=== Проверка кластера ==="

# Информация о кластере
kubectl exec -it redis-0 -- redis-cli cluster info

# Список нод
kubectl exec -it redis-0 -- redis-cli cluster nodes

# Количество ключей
kubectl exec -it redis-0 -- redis-cli dbsize

# Информация о памяти
kubectl exec -it redis-0 -- redis-cli info memory

echo ""
echo "=== Тестирование ==="

# Записать тестовые данные
kubectl exec -it redis-0 -- redis-cli -c set test1 "value1"
kubectl exec -it redis-0 -- redis-cli -c set test2 "value2"
kubectl exec -it redis-0 -- redis-cli -c set test3 "value3"

# Прочитать данные
kubectl exec -it redis-0 -- redis-cli -c get test1

# Прочитать с любой ноды (cluster mode)
kubectl exec -it redis-1 -- redis-cli -c get test1

# Проверить на какой ноде хранится ключ
kubectl exec -it redis-0 -- redis-cli cluster keyslot test1

echo ""
echo "=== Подключение ==="

# Port-forward для локального доступа
kubectl port-forward svc/redis 6379:6379 &

# Подключиться локально
redis-cli -p 6379 -c

# Подключение из другого пода
kubectl run redis-client --rm -it --image=redis:7.2-alpine -- sh
# Внутри пода:
# redis-cli -h redis.default.svc.cluster.local -p 6379 -c

echo ""
echo "=== Масштабирование ==="

# Увеличить до 6 мастеров (будет 12 подов)
helm upgrade redis ./redis-cluster \
  --set cluster.masters=6 \
  --reuse-values

# Дождаться готовности подов
kubectl rollout status statefulset/redis

# Ребалансировать слоты
kubectl exec -it redis-0 -- \
  redis-cli --cluster rebalance redis-0.redis-headless.default.svc.cluster.local:6379

# Проверить распределение слотов
kubectl exec -it redis-0 -- \
  redis-cli --cluster check redis-0.redis-headless.default.svc.cluster.local:6379

echo ""
echo "=== Мониторинг ==="

# Следить за логами
kubectl logs -f redis-0

# Статистика операций
kubectl exec -it redis-0 -- redis-cli info stats

# Проверить латентность
kubectl exec -it redis-0 -- redis-cli --latency

# Статистика клиентов
kubectl exec -it redis-0 -- redis-cli client list

echo ""
echo "=== Переинициализация кластера ==="

# Удалить Job и запустить заново
kubectl delete job redis-init

# Создать новый Job вручную
cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: redis-reinit
spec:
  template:
    spec:
      restartPolicy: OnFailure
      containers:
      - name: cluster-init
        image: redis:7.2-alpine
        command: ["/bin/sh", "/scripts/create-cluster.sh"]
        volumeMounts:
        - name: scripts
          mountPath: /scripts
      volumes:
      - name: scripts
        configMap:
          name: redis-config
          defaultMode: 0755
EOF

echo ""
echo "=== Обновление конфигурации ==="

# Изменить политику вытеснения
helm upgrade redis ./redis-cluster \
  --set redis.maxmemoryPolicy=volatile-lru \
  --reuse-values

# Изменить уровень логирования
helm upgrade redis ./redis-cluster \
  --set redis.logLevel=verbose \
  --reuse-values

echo ""
echo "=== Удаление ==="

# Удалить релиз
helm uninstall redis

# Проверить что все удалено
kubectl get all -l app=redis-cluster

# Принудительно удалить поды (если висят)
kubectl delete pods -l app=redis-cluster --force --grace-period=0

echo ""
echo "=== Полезные команды ==="

# Зайти в под
kubectl exec -it redis-0 -- sh

# Посмотреть конфигурацию Redis
kubectl exec -it redis-0 -- cat /data/redis.conf

# Посмотреть nodes.conf
kubectl exec -it redis-0 -- cat /data/nodes.conf

# Посмотреть все ключи (осторожно в продакшене!)
kubectl exec -it redis-0 -- redis-cli --scan

# Очистить все данные
kubectl exec -it redis-0 -- redis-cli flushall

# Benchmark
kubectl exec -it redis-0 -- redis-benchmark -c 50 -n 10000
