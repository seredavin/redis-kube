#!/bin/sh
set -e

echo "Waiting for all Redis nodes to be ready..."

# Read from environment variables
REPLICAS=${REDIS_CLUSTER_REPLICAS:-6}
MASTERS=${REDIS_CLUSTER_MASTERS:-3}
TIMEOUT=${REDIS_INIT_TIMEOUT:-300}
PORT=${REDIS_PORT:-6379}
NODES=${REDIS_CLUSTER_NODES}
ELAPSED=0

# Wait for all nodes to be reachable
while [ $ELAPSED -lt $TIMEOUT ]; do
  READY=0
  for NODE in $NODES; do
    if redis-cli -h ${NODE%:*} -p $PORT ping > /dev/null 2>&1; then
      READY=$((READY + 1))
    fi
  done

  echo "Ready nodes: $READY/$REPLICAS"

  if [ $READY -eq $REPLICAS ]; then
    echo "All nodes are ready!"
    break
  fi

  sleep 2
  ELAPSED=$((ELAPSED + 2))
done

if [ $ELAPSED -ge $TIMEOUT ]; then
  echo "Timeout waiting for nodes to be ready"
  exit 1
fi

# Check if cluster is already initialized
FIRST_NODE=${REDIS_FIRST_NODE}

if redis-cli -h $FIRST_NODE -p $PORT cluster info | grep -q "cluster_state:ok"; then
  echo "Cluster is already initialized and healthy"
  exit 0
fi

echo "Creating Redis Cluster..."
echo "Masters: $MASTERS"
echo "Nodes: $NODES"

# Create cluster with replicas
redis-cli --cluster create $NODES \
  --cluster-replicas 1 \
  --cluster-yes

echo "Cluster created successfully!"

# Verify cluster status
redis-cli -h $FIRST_NODE -p $PORT cluster info
redis-cli -h $FIRST_NODE -p $PORT cluster nodes

