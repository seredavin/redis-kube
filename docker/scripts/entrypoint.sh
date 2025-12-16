#!/bin/sh
set -e

echo "Starting Redis Cluster node..."

# Get pod's IP address
POD_IP=$(hostname -i)
echo "Pod IP: $POD_IP"

# Copy base redis.conf
cp /config/redis.conf /data/redis.conf

# Set cluster-announce-ip to pod's IP
echo "cluster-announce-ip $POD_IP" >> /data/redis.conf

# Apply any additional configuration from environment variables
if [ -n "$REDIS_MAXMEMORY" ]; then
  echo "maxmemory $REDIS_MAXMEMORY" >> /data/redis.conf
fi

if [ -n "$REDIS_MAXMEMORY_POLICY" ]; then
  echo "maxmemory-policy $REDIS_MAXMEMORY_POLICY" >> /data/redis.conf
fi

echo "Configuration ready, starting Redis..."

# Start Redis server
exec redis-server /data/redis.conf

