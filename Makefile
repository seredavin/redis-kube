.PHONY: help install install-dev install-prod uninstall status test clean lint

# Переменные
RELEASE_NAME ?= redis
NAMESPACE ?= default
CHART_DIR = redis-cluster

help: ## Показать эту справку
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

install: ## Установить Redis Cluster с дефолтными настройками
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE)

install-dev: ## Установить для dev окружения
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f values-examples/dev.yaml

install-prod: ## Установить для production окружения
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f values-examples/production.yaml

install-high-mem: ## Установить с большим объемом памяти
	helm install $(RELEASE_NAME) $(CHART_DIR) -n $(NAMESPACE) -f values-examples/high-memory.yaml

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
