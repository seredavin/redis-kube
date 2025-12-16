#!/bin/bash

NAMESPACE="${1:-redis-cluster}"
RELEASE_NAME="${2:-redis}"

echo "🌐 Запускаю port-forward..."
echo ""
echo "Grafana:    http://localhost:3000 (admin/admin)"
echo "Prometheus: http://localhost:9090"
echo ""
echo "⚠️  Для остановки нажмите Ctrl+C"
echo ""

cleanup() {
    echo ""
    echo "🛑 Останавливаю port-forward..."
    kill $grafana_pid $prometheus_pid 2>/dev/null || true
    exit 0
}

trap cleanup INT TERM

# Временные файлы для логов
grafana_log=$(mktemp)
prometheus_log=$(mktemp)

# Запускаем port-forward (используем полное имя с chart name)
kubectl port-forward svc/${RELEASE_NAME}-redis-cluster-grafana 3000:3000 -n ${NAMESPACE} >"$grafana_log" 2>&1 &
grafana_pid=$!

kubectl port-forward svc/${RELEASE_NAME}-redis-cluster-prometheus 9090:9090 -n ${NAMESPACE} >"$prometheus_log" 2>&1 &
prometheus_pid=$!

# Даём время на инициализацию подключения
sleep 3

# Проверяем что процессы живы
if ! kill -0 $grafana_pid 2>/dev/null; then
    echo "❌ Ошибка запуска Grafana port-forward"
    cat "$grafana_log"
    rm -f "$grafana_log" "$prometheus_log"
    exit 1
fi

if ! kill -0 $prometheus_pid 2>/dev/null; then
    echo "❌ Ошибка запуска Prometheus port-forward"
    cat "$prometheus_log"
    rm -f "$grafana_log" "$prometheus_log"
    exit 1
fi

# Убираем временные файлы
rm -f "$grafana_log" "$prometheus_log"

echo "✅ Port-forward запущен (PIDs: Grafana=$grafana_pid, Prometheus=$prometheus_pid)"
echo ""

# Бесконечный цикл - держим скрипт запущенным
while kill -0 $grafana_pid 2>/dev/null && kill -0 $prometheus_pid 2>/dev/null; do
    sleep 5
done

# Если один из процессов упал
echo ""
echo "⚠️  Port-forward завершился неожиданно"
cleanup

