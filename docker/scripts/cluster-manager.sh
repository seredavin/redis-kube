#!/bin/sh
set -e

echo "========================================"
echo "Redis Cluster Manager starting..."
echo "========================================"

# Read configuration from environment variables
REPLICAS=${REDIS_CLUSTER_REPLICAS:-6}
MASTERS=${REDIS_CLUSTER_MASTERS:-3}
PORT=${REDIS_PORT:-6379}
FIRST_NODE=${REDIS_FIRST_NODE}
NODES=${REDIS_CLUSTER_NODES}
CHECK_INTERVAL=${REDIS_CHECK_INTERVAL:-30}
INIT_TIMEOUT=${REDIS_INIT_TIMEOUT:-300}

# Function to wait for all nodes to be ready
wait_for_nodes() {
  echo "Waiting for all Redis nodes to be ready..."
  ELAPSED=0

  while [ $ELAPSED -lt $INIT_TIMEOUT ]; do
    READY=0
    for NODE in $NODES; do
      if redis-cli -h ${NODE%:*} -p $PORT ping > /dev/null 2>&1; then
        READY=$((READY + 1))
      fi
    done

    echo "Ready nodes: $READY/$REPLICAS"

    if [ $READY -eq $REPLICAS ]; then
      echo "All nodes are ready!"
      return 0
    fi

    sleep 2
    ELAPSED=$((ELAPSED + 2))
  done

  echo "WARNING: Not all nodes are ready after timeout"
  return 1
}

# Function to find a healthy node to query
find_healthy_node() {
  # Try all nodes until we find one that responds and is part of the cluster
  for NODE in $NODES; do
    NODE_HOST=${NODE%:*}
    if redis-cli -h $NODE_HOST -p $PORT ping > /dev/null 2>&1; then
      # Check if this node knows about the cluster (not isolated)
      KNOWN=$(redis-cli -h $NODE_HOST -p $PORT cluster info 2>/dev/null | grep "cluster_known_nodes:" | cut -d: -f2 | tr -d '\r')
      if [ "$KNOWN" -gt 1 ] 2>/dev/null; then
        echo "$NODE_HOST"
        return 0
      fi
    fi
  done
  
  # If no node with cluster knowledge, return first node anyway
  echo "$FIRST_NODE"
  return 0
}

# Function to check cluster health
check_cluster_health() {
  # Find a healthy node to query
  QUERY_NODE=$(find_healthy_node)
  
  # Check if query node is reachable
  if ! redis-cli -h $QUERY_NODE -p $PORT ping > /dev/null 2>&1; then
    echo "ERROR: Cannot reach any cluster node"
    return 1
  fi

  echo "Querying node: $QUERY_NODE"

  # Get cluster info
  CLUSTER_STATE=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_state:" | cut -d: -f2 | tr -d '\r')
  SLOTS_ASSIGNED=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_slots_assigned:" | cut -d: -f2 | tr -d '\r')
  SLOTS_OK=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_slots_ok:" | cut -d: -f2 | tr -d '\r')
  SLOTS_FAIL=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_slots_fail:" | cut -d: -f2 | tr -d '\r')

  # Check for failed nodes (only "fail", not "pfail")
  FAILED_COUNT=$(redis-cli -h $QUERY_NODE -p $PORT cluster nodes 2>/dev/null | grep -E " (master|slave),fail " | wc -l || echo "0")

  # Check number of nodes in cluster
  KNOWN_NODES=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_known_nodes:" | cut -d: -f2 | tr -d '\r')

  echo "Cluster state: $CLUSTER_STATE"
  echo "Slots assigned: $SLOTS_ASSIGNED"
  echo "Slots ok: $SLOTS_OK"
  echo "Slots fail: $SLOTS_FAIL"
  echo "Failed nodes: $FAILED_COUNT"
  echo "Known nodes: $KNOWN_NODES (expected: $REPLICAS)"

  # Check if cluster is healthy (no failed nodes, all slots covered, all nodes present)
  if [ "$CLUSTER_STATE" = "ok" ] && [ "$SLOTS_OK" = "16384" ] && [ "$SLOTS_FAIL" = "0" ] && [ "$FAILED_COUNT" = "0" ] && [ "$KNOWN_NODES" = "$REPLICAS" ]; then
    return 0
  else
    return 1
  fi
}

# Function to check if cluster is in CRITICAL state (requires full recreate)
check_cluster_critical() {
  # Find a healthy node to query
  QUERY_NODE=$(find_healthy_node)
  
  # Check if query node is reachable
  if ! redis-cli -h $QUERY_NODE -p $PORT ping > /dev/null 2>&1; then
    echo "CRITICAL: Cannot reach any cluster node"
    return 0  # Return 0 = CRITICAL
  fi

  # Get cluster info from healthy node
  CLUSTER_STATE=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_state:" | cut -d: -f2 | tr -d '\r')
  SLOTS_OK=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_slots_ok:" | cut -d: -f2 | tr -d '\r')
  SLOTS_FAIL=$(redis-cli -h $QUERY_NODE -p $PORT cluster info 2>/dev/null | grep "cluster_slots_fail:" | cut -d: -f2 | tr -d '\r')

  echo "Critical check - State: $CLUSTER_STATE, Slots OK: $SLOTS_OK, Slots Fail: $SLOTS_FAIL"

  # CRITICAL if:
  # 1. Cluster state is fail AND slots are not fully covered
  # 2. More than 0 slots in fail state
  # 3. Less than 16384 slots are OK (not all slots covered)
  if [ "$CLUSTER_STATE" != "ok" ] || [ "$SLOTS_OK" != "16384" ] || [ "$SLOTS_FAIL" != "0" ]; then
    echo "CRITICAL: Slots not fully covered or cluster state fail"
    return 0  # CRITICAL
  fi

  echo "Not critical: All slots covered by healthy masters (failover succeeded)"
  return 1  # NOT CRITICAL
}

# Function to remove failed nodes
remove_failed_nodes() {
  echo "Checking for failed nodes..."

  FAILED_NODES=$(redis-cli -h $FIRST_NODE -p $PORT cluster nodes 2>/dev/null | grep "fail" | awk '{print $1}')

  if [ -z "$FAILED_NODES" ]; then
    echo "No failed nodes found"
    return 0
  fi

  echo "Found failed nodes, removing them..."

  # Remove failed nodes from all healthy nodes
  for NODE in $NODES; do
    NODE_HOST=${NODE%:*}
    if redis-cli -h $NODE_HOST -p $PORT ping > /dev/null 2>&1; then
      for FAILED_ID in $FAILED_NODES; do
        echo "Forgetting node $FAILED_ID on $NODE_HOST..."
        redis-cli -h $NODE_HOST -p $PORT cluster forget $FAILED_ID 2>/dev/null || true
      done
    fi
  done

  sleep 2
  echo "Failed nodes removed"
}

# Function to add missing nodes to cluster
add_missing_nodes() {
  echo "Checking for missing nodes..."

  # Get current cluster node IPs
  CLUSTER_IPS=$(redis-cli -h $FIRST_NODE -p $PORT cluster nodes 2>/dev/null | awk '{print $2}' | cut -d: -f1 | sort | uniq)

  MISSING_COUNT=0
  MISSING_NODES=""

  # Check each expected node
  for NODE in $NODES; do
    NODE_HOST=${NODE%:*}

    # Resolve hostname to IP to compare with cluster IPs
    NODE_IP=$(getent hosts $NODE_HOST 2>/dev/null | awk '{ print $1 }' | head -n1)
    if [ -z "$NODE_IP" ]; then
      NODE_IP=$(nslookup $NODE_HOST 2>/dev/null | grep -A1 "Name:" | tail -n1 | awk '{print $2}')
    fi

    if [ -z "$NODE_IP" ]; then
      echo "WARNING: Could not resolve IP for $NODE_HOST, skipping"
      continue
    fi

    # Check if this node's IP is in cluster
    if ! echo "$CLUSTER_IPS" | grep -q "^${NODE_IP}$"; then
      echo "Node $NODE_HOST ($NODE_IP) is missing from cluster"
      MISSING_COUNT=$((MISSING_COUNT + 1))
      MISSING_NODES="$MISSING_NODES $NODE_HOST"
    fi
  done

  if [ $MISSING_COUNT -eq 0 ]; then
    echo "All nodes are present in cluster"
    return 0
  fi

  echo "Found $MISSING_COUNT missing node(s), adding them..."

  # Add missing nodes to cluster
  for NODE_HOST in $MISSING_NODES; do
    echo "Adding $NODE_HOST to cluster..."

    # Check if node is reachable
    if ! redis-cli -h $NODE_HOST -p $PORT ping > /dev/null 2>&1; then
      echo "WARNING: Node $NODE_HOST is not reachable, skipping"
      continue
    fi

    # Get node info to check if it's already in a cluster
    NODE_CLUSTER_STATE=$(redis-cli -h $NODE_HOST -p $PORT cluster info 2>/dev/null | grep "cluster_state:" | cut -d: -f2 | tr -d '\r')

    # If node thinks it's in a cluster, reset it first
    if [ "$NODE_CLUSTER_STATE" != "" ]; then
      echo "Resetting node $NODE_HOST first..."
      redis-cli -h $NODE_HOST -p $PORT CLUSTER RESET SOFT 2>/dev/null || true
      sleep 2
    fi

    # Resolve hostname to IP address for CLUSTER MEET
    NODE_IP=$(getent hosts $NODE_HOST | awk '{ print $1 }')
    if [ -z "$NODE_IP" ]; then
      echo "WARNING: Could not resolve IP for $NODE_HOST, trying nslookup..."
      NODE_IP=$(nslookup $NODE_HOST | grep -A1 "Name:" | tail -n1 | awk '{print $2}')
    fi

    if [ -z "$NODE_IP" ]; then
      echo "ERROR: Could not resolve IP for $NODE_HOST, skipping"
      continue
    fi

    # Add node to cluster using CLUSTER MEET with IP
    echo "Executing: redis-cli -h $FIRST_NODE -p $PORT cluster meet $NODE_IP $PORT"
    redis-cli -h $FIRST_NODE -p $PORT cluster meet $NODE_IP $PORT

    sleep 3
    echo "Node $NODE_HOST ($NODE_IP) added to cluster"
  done

  echo "Waiting for cluster to stabilize..."
  sleep 5

  echo "Missing nodes have been added"
  return 0
}

# Function to rebalance master/replica roles
rebalance_replicas() {
  echo "Checking master/replica balance..."

  # Get all nodes info
  CLUSTER_NODES=$(redis-cli -h $FIRST_NODE -p $PORT cluster nodes 2>/dev/null)

  # Find orphaned masters (masters without slots)
  ORPHANED_MASTERS=$(echo "$CLUSTER_NODES" | grep "master" | grep -v "connected [0-9]" | awk '{print $1, $2}')

  # Find masters with slots (only IDs)
  MASTERS_WITH_SLOTS=$(echo "$CLUSTER_NODES" | grep "master" | grep "connected [0-9]" | awk '{print $1}')

  if [ -z "$ORPHANED_MASTERS" ]; then
    echo "No orphaned masters found"
    
    # Check if we need to rebalance existing replicas
    NEED_REBALANCE=0
    for MASTER_ID in $MASTERS_WITH_SLOTS; do
      REPLICA_COUNT=$(echo "$CLUSTER_NODES" | grep "slave" | awk -v mid="$MASTER_ID" '$4 == mid {count++} END {print count+0}')
      if [ $REPLICA_COUNT -ne 1 ]; then
        NEED_REBALANCE=1
        break
      fi
    done

    if [ $NEED_REBALANCE -eq 0 ]; then
      echo "Replica balance is good (each master has 1 replica)"
      return 0
    fi
  else
    echo "Found orphaned master(s):"
    echo "$ORPHANED_MASTERS"
  fi

  # Build a list of masters with their current replica counts
  echo "Analyzing replica distribution..."
  MASTERS_NEEDING_REPLICAS=""
  MASTERS_WITH_EXTRA_REPLICAS=""

  for MASTER_ID in $MASTERS_WITH_SLOTS; do
    REPLICA_COUNT=$(echo "$CLUSTER_NODES" | grep "slave" | awk -v mid="$MASTER_ID" '$4 == mid {count++} END {print count+0}')
    echo "  Master $MASTER_ID has $REPLICA_COUNT replica(s)"

    if [ $REPLICA_COUNT -eq 0 ]; then
      MASTERS_NEEDING_REPLICAS="$MASTERS_NEEDING_REPLICAS $MASTER_ID"
    elif [ $REPLICA_COUNT -gt 1 ]; then
      MASTERS_WITH_EXTRA_REPLICAS="$MASTERS_WITH_EXTRA_REPLICAS $MASTER_ID"
    fi
  done

  # First, assign orphaned masters to masters without replicas
  if [ -n "$ORPHANED_MASTERS" ]; then
    echo "Assigning orphaned masters as replicas..."
    
    echo "$ORPHANED_MASTERS" | while read ORPHAN_ID ORPHAN_ADDR; do
      if [ -z "$ORPHAN_ID" ]; then
        continue
      fi

      ORPHAN_IP=$(echo $ORPHAN_ADDR | cut -d: -f1)
      echo "Processing orphaned master $ORPHAN_ID ($ORPHAN_IP)..."

      # Get fresh list of masters needing replicas
      CLUSTER_NODES_FRESH=$(redis-cli -h $FIRST_NODE -p $PORT cluster nodes 2>/dev/null)
      BEST_MASTER=""
      MIN_REPLICAS=999

      for MASTER_ID in $MASTERS_WITH_SLOTS; do
        REPLICA_COUNT=$(echo "$CLUSTER_NODES_FRESH" | grep "slave" | awk -v mid="$MASTER_ID" '$4 == mid {count++} END {print count+0}')

        if [ $REPLICA_COUNT -lt $MIN_REPLICAS ]; then
          MIN_REPLICAS=$REPLICA_COUNT
          BEST_MASTER=$MASTER_ID
        fi
      done

      if [ -n "$BEST_MASTER" ]; then
        echo "Assigning orphaned master $ORPHAN_ID as replica of $BEST_MASTER..."
        redis-cli -h $ORPHAN_IP -p $PORT CLUSTER REPLICATE $BEST_MASTER
        
        if [ $? -eq 0 ]; then
          echo "Successfully assigned $ORPHAN_ID as replica of $BEST_MASTER"
          sleep 2
        else
          echo "Failed to assign replica role"
        fi
      fi
    done
  fi

  # Second, rebalance excess replicas
  if [ -n "$MASTERS_WITH_EXTRA_REPLICAS" ] && [ -n "$MASTERS_NEEDING_REPLICAS" ]; then
    echo "Rebalancing excess replicas..."
    
    for MASTER_WITH_EXTRA in $MASTERS_WITH_EXTRA_REPLICAS; do
      # Get fresh cluster state
      CLUSTER_NODES_FRESH=$(redis-cli -h $FIRST_NODE -p $PORT cluster nodes 2>/dev/null)
      
      # Count current replicas
      CURRENT_REPLICA_COUNT=$(echo "$CLUSTER_NODES_FRESH" | grep "slave" | awk -v mid="$MASTER_WITH_EXTRA" '$4 == mid {count++} END {print count+0}')
      
      if [ $CURRENT_REPLICA_COUNT -le 1 ]; then
        continue
      fi

      # Get list of its replicas
      REPLICAS=$(echo "$CLUSTER_NODES_FRESH" | grep "slave" | awk -v mid="$MASTER_WITH_EXTRA" '$4 == mid {print $1, $2}')
      
      # Move extra replicas to masters without replicas
      echo "$REPLICAS" | tail -n +2 | while read REPLICA_ID REPLICA_ADDR; do
        if [ -z "$REPLICA_ID" ]; then
          continue
        fi

        REPLICA_IP=$(echo $REPLICA_ADDR | cut -d: -f1)
        
        # Find a master without replicas
        CLUSTER_NODES_LATEST=$(redis-cli -h $FIRST_NODE -p $PORT cluster nodes 2>/dev/null)
        TARGET_MASTER=""

        for MASTER_ID in $MASTERS_WITH_SLOTS; do
          REPLICA_COUNT=$(echo "$CLUSTER_NODES_LATEST" | grep "slave" | awk -v mid="$MASTER_ID" '$4 == mid {count++} END {print count+0}')
          
          if [ $REPLICA_COUNT -eq 0 ]; then
            TARGET_MASTER=$MASTER_ID
            break
          fi
        done

        if [ -n "$TARGET_MASTER" ]; then
          echo "Reassigning replica $REPLICA_ID from $MASTER_WITH_EXTRA to $TARGET_MASTER..."
          redis-cli -h $REPLICA_IP -p $PORT CLUSTER REPLICATE $TARGET_MASTER
          
          if [ $? -eq 0 ]; then
            echo "Successfully reassigned replica $REPLICA_ID"
            sleep 2
          else
            echo "Failed to reassign replica"
          fi
        fi
      done
    done
  fi

  echo "Replica rebalancing complete"
  return 0
}

# Function to reset and recreate cluster
recreate_cluster() {
  echo "========================================"
  echo "Recreating Redis Cluster..."
  echo "========================================"

  # Reset all nodes
  echo "Resetting all nodes..."
  for NODE in $NODES; do
    NODE_HOST=${NODE%:*}
    echo "Resetting $NODE_HOST..."
    redis-cli -h $NODE_HOST -p $PORT FLUSHALL 2>/dev/null || true
    redis-cli -h $NODE_HOST -p $PORT CLUSTER RESET HARD 2>/dev/null || true
  done

  sleep 5

  # Create cluster
  echo "Creating cluster with $MASTERS masters..."
  redis-cli --cluster create $NODES \
    --cluster-replicas 1 \
    --cluster-yes

  echo "Cluster recreated successfully!"

  # Wait for cluster to stabilize before verification
  echo "Waiting for cluster roles to propagate..."
  sleep 10

  # Verify
  redis-cli -h $FIRST_NODE -p $PORT cluster info
  echo "Verifying cluster node roles..."
  redis-cli -h $FIRST_NODE -p $PORT cluster nodes
}

# Main loop
echo "Initial cluster setup..."

# Wait for nodes on first start
if ! wait_for_nodes; then
  echo "ERROR: Failed to wait for nodes"
  exit 1
fi

# Check if cluster needs initialization
if ! check_cluster_health; then
  echo "Cluster is not healthy, checking if initialization needed..."
  
  # Check if it's a critical situation (no slots covered)
  if check_cluster_critical; then
    echo "Cluster is not initialized or critically broken, creating..."
    remove_failed_nodes
    recreate_cluster
  else
    echo "Cluster has coverage but unhealthy state, attempting recovery..."
    remove_failed_nodes
    add_missing_nodes
    rebalance_replicas
    
    sleep 10
    
    if ! check_cluster_health; then
      if check_cluster_critical; then
        echo "Recovery failed, recreating cluster..."
        recreate_cluster
      else
        echo "Will continue with current state and retry on next cycle"
      fi
    else
      echo "Cluster recovered during initialization"
    fi
  fi
else
  echo "Cluster is already healthy"
fi

echo "========================================"
echo "Entering monitoring loop..."
echo "Check interval: ${CHECK_INTERVAL}s"
echo "========================================"

# Monitoring loop
while true; do
  sleep $CHECK_INTERVAL

  echo ""
  echo "----------------------------------------"
  echo "Checking cluster health at $(date)"
  echo "----------------------------------------"

  if ! check_cluster_health; then
    echo "WARNING: Cluster is unhealthy!"
    
    # First check if situation is CRITICAL (slots not covered)
    if check_cluster_critical; then
      echo "CRITICAL: Slots not covered, immediate recreate needed!"
      recreate_cluster
    else
      echo "Non-critical: Slots covered (failover succeeded), attempting graceful recovery..."
      
      # Try graceful recovery
      remove_failed_nodes
      add_missing_nodes
      rebalance_replicas

      # Give more time for cluster to stabilize after failover
      echo "Waiting for cluster to stabilize after failover..."
      sleep 10

      # Check again
      if ! check_cluster_health; then
        echo "Still unhealthy after graceful recovery"
        
        # Check if CRITICAL now
        if check_cluster_critical; then
          echo "Cluster is now critical, recreating..."
          recreate_cluster
        else
          echo "Slots still covered, will retry on next check cycle"
          echo "This may happen if failover is in progress or nodes are syncing"
        fi
      else
        echo "Cluster recovered successfully after graceful recovery"
      fi
    fi
  else
    # Even if cluster is healthy, check for missing nodes
    add_missing_nodes

    # Rebalance replicas if needed
    rebalance_replicas
  fi
done

