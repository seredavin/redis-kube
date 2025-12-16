#!/bin/bash
set -e

# Configuration
DEFAULT_REGISTRY="your-registry.example.com"
DEFAULT_IMAGE_NAME="redis-cluster"
DEFAULT_TAG="7.2.12"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Parse arguments
REGISTRY=${1:-$DEFAULT_REGISTRY}
IMAGE_NAME=${2:-$DEFAULT_IMAGE_NAME}
TAG=${3:-$DEFAULT_TAG}

IMAGE="${REGISTRY}/${IMAGE_NAME}:${TAG}"

echo -e "${YELLOW}=== Redis Cluster Docker Image Builder ===${NC}"
echo ""
echo "Configuration:"
echo "  Registry: ${REGISTRY}"
echo "  Image Name: ${IMAGE_NAME}"
echo "  Tag: ${TAG}"
echo "  Full Image: ${IMAGE}"
echo ""

# Check if we're in the right directory
if [ ! -f "Dockerfile" ]; then
    echo -e "${RED}Error: Dockerfile not found. Please run this script from the docker/ directory.${NC}"
    exit 1
fi

# Build image
echo -e "${YELLOW}Step 1/3: Building Docker image...${NC}"
if docker build -t ${IMAGE} .; then
    echo -e "${GREEN}✓ Image built successfully${NC}"
else
    echo -e "${RED}✗ Failed to build image${NC}"
    exit 1
fi

echo ""

# Test image
echo -e "${YELLOW}Step 2/3: Testing image...${NC}"
echo "Checking Redis version..."
docker run --rm ${IMAGE} redis-cli --version

echo "Checking scripts..."
docker run --rm ${IMAGE} ls -la /usr/local/bin/ | grep -E "(entrypoint|cluster)" || {
    echo -e "${RED}✗ Scripts not found in image${NC}"
    exit 1
}

echo -e "${GREEN}✓ Image tests passed${NC}"
echo ""

# Ask to push
echo -e "${YELLOW}Step 3/3: Push to registry?${NC}"
read -p "Do you want to push ${IMAGE} to registry? (y/N): " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    echo "Pushing image..."
    if docker push ${IMAGE}; then
        echo -e "${GREEN}✓ Image pushed successfully${NC}"
    else
        echo -e "${RED}✗ Failed to push image${NC}"
        exit 1
    fi
else
    echo "Skipping push."
fi

echo ""
echo -e "${GREEN}=== Done! ===${NC}"
echo ""
echo "To use this image, update your values.yaml:"
echo ""
echo "  redis:"
echo "    image:"
echo "      repository: ${REGISTRY}/${IMAGE_NAME}"
echo "      tag: \"${TAG}\""
echo ""
echo "Or install with:"
echo "  helm install redis ./redis-cluster \\"
echo "    --set redis.image.repository=${REGISTRY}/${IMAGE_NAME} \\"
echo "    --set redis.image.tag=${TAG} \\"
echo "    -n redis-cluster"
echo ""

