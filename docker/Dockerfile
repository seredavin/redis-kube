FROM redis:7.2.12-alpine

# Install required tools
RUN apk add --no-cache \
    bash \
    coreutils \
    bind-tools

# Copy scripts
COPY scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY scripts/create-cluster.sh /usr/local/bin/create-cluster.sh
COPY scripts/cluster-manager.sh /usr/local/bin/cluster-manager.sh

# Make scripts executable
RUN chmod +x /usr/local/bin/entrypoint.sh \
    /usr/local/bin/create-cluster.sh \
    /usr/local/bin/cluster-manager.sh

# Use shell as entrypoint to allow args-based script execution
ENTRYPOINT ["/bin/sh", "-c"]

# Default: run Redis entrypoint
CMD ["/usr/local/bin/entrypoint.sh"]

