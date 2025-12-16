.PHONY: help install install-dev install-prod uninstall status test clean lint

# Переменные
RELEASE_NAME ?= redis
NAMESPACE ?= redis-cluster
CHART_DIR = redis-cluster
IMAGE_NAME ?= redis-cluster
IMAGE_TAG ?= 7.2.12

help: ## Показать эту справку
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

##############################################
# 🚀 QUICK START для Minikube
##############################################

minikube-full: ## 🚀 Полный запуск в Minikube (образ + установка + ссылки)
	@echo "=========================================="
	@echo "🚀 Полный запуск Redis Cluster в Minikube"
	@echo "=========================================="
	@echo ""
	@echo "📦 Шаг 1/5: Сборка Docker образа..."
	@cd docker && eval $$(minikube docker-env) && docker build -t $(IMAGE_NAME):$(IMAGE_TAG) . || { echo "❌ Ошибка сборки образа"; exit 1; }
	@echo "✅ Образ собран"
	@echo ""
	@echo "🗑️  Шаг 2/5: Удаление старого релиза (если есть)..."
	@helm uninstall $(RELEASE_NAME) -n $(NAMESPACE) 2>/dev/null || echo "   (релиз не найден, пропускаем)"
	@echo ""
	@echo "📦 Шаг 3/5: Установка с полным стеком (Redis + Prometheus + Grafana + Chaos)..."
	@kubectl create namespace $(NAMESPACE) 2>/dev/null || true
	@helm install $(RELEASE_NAME) $(CHART_DIR) \
		--set redis.image.repository=$(IMAGE_NAME) \
		--set redis.image.tag=$(IMAGE_TAG) \
		-f $(CHART_DIR)/values-dev-chaos.yaml \
		-n $(NAMESPACE) || { echo "❌ Ошибка установки"; exit 1; }
	@echo "✅ Установка завершена"
	@echo ""
	@echo "⏳ Шаг 4/5: Ожидание готовности подов (60 сек)..."
	@sleep 60
	@kubectl get pods -n $(NAMESPACE)
	@echo ""
	@echo "🌐 Шаг 5/5: Запуск port-forward..."
	@echo ""
	@echo "=========================================="
	@echo "✅ Redis Cluster готов!"
	@echo "=========================================="
	@echo ""
	@echo "📊 Grafana UI:"
	@echo "   🔗 http://localhost:3000"
	@echo "   👤 Логин: admin / Пароль: admin"
	@echo ""
	@echo "📈 Prometheus UI:"
	@echo "   🔗 http://localhost:9090"
	@echo ""
	@echo "🔥 Chaos Testing:"
	@echo "   Автоматически генерирует нагрузку и убивает поды"
	@echo "   Логи: make chaos-logs NAMESPACE=$(NAMESPACE)"
	@echo ""
	@echo "📊 Дашборды в Grafana:"
	@echo "   - Redis Cluster (ID: 21914)"
	@echo "   - Redis Dashboard (ID: 11835)"
	@echo "   - Redis Cluster Alt (ID: 14615)"
	@echo "   - Redis Cluster Overview (встроенный)"
	@echo ""
	@echo "🔗 Прямые ссылки:"
	@echo "   http://localhost:3000/d/imported-21914/redis-cluster"
	@echo ""
	@echo "⚡ Команды:"
	@echo "   make grafana NAMESPACE=$(NAMESPACE)    - Открыть Grafana"
	@echo "   make prometheus NAMESPACE=$(NAMESPACE) - Открыть Prometheus"
	@echo "   make chaos-logs NAMESPACE=$(NAMESPACE) - Логи chaos testing"
	@echo "   make status NAMESPACE=$(NAMESPACE)     - Статус кластера"
	@echo "   make minikube-stop                     - Остановить все"
	@echo ""
	@echo "=========================================="
	@echo ""
	@sleep 3
	@./scripts/port-forward.sh $(NAMESPACE) $(RELEASE_NAME)

minikube-forward: ## 🌐 Запустить port-forward для Grafana и Prometheus
	@./scripts/port-forward.sh $(NAMESPACE) $(RELEASE_NAME)

minikube-stop: ## 🛑 Остановить и удалить все из Minikube
	@echo "🛑 Удаление Redis Cluster из Minikube..."
	@helm uninstall $(RELEASE_NAME) -n $(NAMESPACE) || true
	@echo "🗑️  Удаление namespace..."
	@kubectl delete namespace $(NAMESPACE) --grace-period=0 --force 2>/dev/null || true
	@echo "✅ Очистка завершена"

minikube-status: ## 📊 Показать статус всех компонентов в Minikube
	@echo "=========================================="
	@echo "📊 Статус Redis Cluster в Minikube"
	@echo "=========================================="
	@echo ""
	@echo "=== Pods ==="
	@kubectl get pods -n $(NAMESPACE) 2>/dev/null || echo "Namespace не найден"
	@echo ""
	@echo "=== Services ==="
	@kubectl get svc -n $(NAMESPACE) 2>/dev/null || echo "Services не найдены"
	@echo ""
	@echo "=== PVC ==="
	@kubectl get pvc -n $(NAMESPACE) 2>/dev/null || echo "PVC не найдены"
	@echo ""

##############################################
# Остальные команды
##############################################

install: ## Установить Redis Cluster с дефолтными настройками
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE)

install-dev: ## Установить для dev окружения
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f values-examples/dev.yaml

install-prod: ## Установить для production окружения
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f values-examples/production.yaml

install-high-mem: ## Установить с большим объемом памяти
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f values-examples/high-memory.yaml

install-metrics: ## Установить с включенными метриками (без Prometheus)
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f $(CHART_DIR)/values-metrics.yaml

install-dev-full: ## Установить для dev с Prometheus и метриками
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f $(CHART_DIR)/values-dev.yaml

install-prod-metrics: ## Установить для prod с метриками (Prometheus уже есть)
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f $(CHART_DIR)/values-prod.yaml

install-dev-chaos: ## Установить для dev с полным стеком + chaos testing
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f $(CHART_DIR)/values-dev-chaos.yaml

upgrade: ## Обновить существующий релиз
	helm upgrade $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) --reuse-values

uninstall: ## Удалить Redis Cluster
	helm uninstall $(RELEASE_NAME) -n $(NAMESPACE)

status: ## Показать статус кластера
	@echo "=== Helm Release ==="
	helm status $(RELEASE_NAME) -n $(NAMESPACE)
	@echo ""
	@echo "=== Pods ==="
	kubectl get pods -l app=redis-cluster -n $(NAMESPACE)
	@echo ""
	@echo "=== Services ==="
	kubectl get svc -l app=redis-cluster -n $(NAMESPACE)
	@echo ""
	@echo "=== Job Status ==="
	kubectl get job -l app.kubernetes.io/component=cluster-init -n $(NAMESPACE)

cluster-info: ## Показать информацию о кластере Redis
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli cluster info

cluster-nodes: ## Показать ноды кластера
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli cluster nodes

test: ## Запустить тесты
	@echo "Записываем тестовые данные..."
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli -c set test1 "value1"
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli -c set test2 "value2"
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli -c set test3 "value3"
	@echo ""
	@echo "Читаем данные..."
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli -c get test1
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli -c get test2
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli -c get test3
	@echo ""
	@echo "Тест пройден успешно!"

benchmark: ## Запустить benchmark
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-benchmark -c 50 -n 10000

port-forward: ## Создать port-forward для локального доступа
	kubectl port-forward svc/$(RELEASE_NAME) 6379:6379 -n $(NAMESPACE)

logs: ## Показать логи первого пода
	kubectl logs -f $(RELEASE_NAME)-0 -n $(NAMESPACE)

logs-init: ## Показать логи Job инициализации
	kubectl logs -f job/$(RELEASE_NAME)-init -n $(NAMESPACE)

shell: ## Зайти в shell первого пода
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- sh

cli: ## Запустить redis-cli в первом поде
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- redis-cli -c

metrics: ## Получить метрики Prometheus (требуется metrics.enabled=true)
	@echo "Открываю порт для метрик..."
	@echo "Метрики доступны на http://localhost:9121/metrics"
	kubectl port-forward svc/$(RELEASE_NAME) 9121:9121 -n $(NAMESPACE)

metrics-check: ## Проверить доступность метрик
	@POD=$$(kubectl get pod -l app=redis-cluster -n $(NAMESPACE) -o jsonpath='{.items[0].metadata.name}'); \
	kubectl exec $$POD -n $(NAMESPACE) -c redis-exporter -- wget -O- -q http://localhost:9121/metrics | head -20

prometheus: ## Открыть Prometheus UI (требуется prometheus.install=true)
	@echo "Открываю Prometheus UI..."
	@echo "Доступен на http://localhost:9090"
	kubectl port-forward svc/$(RELEASE_NAME)-prometheus 9090:9090 -n $(NAMESPACE)

grafana: ## Открыть Grafana UI (требуется grafana.install=true)
	@echo "Открываю Grafana UI..."
	@echo "Доступен на http://localhost:3000"
	@echo "Логин: admin / Пароль: admin"
	kubectl port-forward svc/$(RELEASE_NAME)-grafana 3000:3000 -n $(NAMESPACE)

chaos-logs: ## Показать логи chaos testing (требуется chaosTest.enabled=true)
	kubectl logs -f deployment/$(RELEASE_NAME)-chaos-test -n $(NAMESPACE)

chaos-status: ## Показать статус chaos testing
	@echo "=== Chaos Test Pod ==="
	kubectl get pod -l app.kubernetes.io/component=chaos-test -n $(NAMESPACE)
	@echo ""
	@echo "=== Recent Events ==="
	kubectl get events -n $(NAMESPACE) --sort-by='.lastTimestamp' | grep -E "Killing|Deleted" | tail -10

reinit: ## Переинициализировать кластер
	kubectl delete job $(RELEASE_NAME)-init -n $(NAMESPACE) || true
	helm upgrade $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) --reuse-values

scale: ## Масштабировать кластер (использование: make scale MASTERS=6)
	@if [ -z "$(MASTERS)" ]; then \
		echo "Использование: make scale MASTERS=6"; \
		exit 1; \
	fi
	helm upgrade $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) --set cluster.masters=$(MASTERS) --reuse-values
	@echo "Ожидание готовности подов..."
	kubectl rollout status statefulset/$(RELEASE_NAME) -n $(NAMESPACE)
	@echo "Ребалансировка слотов..."
	kubectl exec -it $(RELEASE_NAME)-0 -n $(NAMESPACE) -- \
		redis-cli --cluster rebalance $(RELEASE_NAME)-0.$(RELEASE_NAME)-headless.$(NAMESPACE).svc.cluster.local:6379

lint: ## Проверить chart на ошибки
	helm lint $(CHART_DIR)

template: ## Показать результат рендеринга шаблонов
	helm template $(RELEASE_NAME) $(CHART_DIR)

clean: ## Очистить все ресурсы
	helm uninstall $(RELEASE_NAME) -n $(NAMESPACE) || true
	kubectl delete job -l app.kubernetes.io/instance=$(RELEASE_NAME) -n $(NAMESPACE) || true
	kubectl delete pods -l app=redis-cluster -n $(NAMESPACE) --force --grace-period=0 || true

package: ## Упаковать chart
	helm package $(CHART_DIR)

dry-run: ## Установить в режиме dry-run
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) --dry-run --debug
