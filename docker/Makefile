.PHONY: build push test

# Configuration - customize these
REGISTRY ?= your-registry.example.com
IMAGE_NAME ?= redis-cluster
TAG ?= 7.2.12

# Full image reference
IMAGE := $(REGISTRY)/$(IMAGE_NAME):$(TAG)

# Build the Docker image
build:
	@echo "Building Docker image: $(IMAGE)"
	docker build -t $(IMAGE) .
	@echo "✓ Image built successfully: $(IMAGE)"

# Push the image to registry
push: build
	@echo "Pushing image to registry: $(IMAGE)"
	docker push $(IMAGE)
	@echo "✓ Image pushed successfully"

# Test the image locally
test: build
	@echo "Testing image..."
	@docker run --rm $(IMAGE) redis-cli --version
	@docker run --rm $(IMAGE) ls -la /usr/local/bin/ | grep -E "(entrypoint|cluster)"
	@echo "✓ Image test passed"

# Show image info
info:
	@echo "Image: $(IMAGE)"
	@echo "Registry: $(REGISTRY)"
	@echo "Name: $(IMAGE_NAME)"
	@echo "Tag: $(TAG)"

# Build for local testing (without pushing)
local: build
	@echo "Tagging for local use as: $(IMAGE_NAME):latest"
	@docker tag $(IMAGE) $(IMAGE_NAME):latest
	@echo "✓ Local image ready: $(IMAGE_NAME):latest"

