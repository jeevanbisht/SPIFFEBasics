#!/usr/bin/env bash
# scripts/teardown.sh — Clean up all Azure resources for this tutorial
set -euo pipefail

RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'; NC='\033[0m'

RG="rg-spiffe-tutorial"
ENV_FILE="$(dirname "$0")/.env"

echo -e "${YELLOW}╔══════════════════════════════════════════════════════╗${NC}"
echo -e "${YELLOW}║  SPIFFE Tutorial — Teardown Azure Resources          ║${NC}"
echo -e "${YELLOW}╚══════════════════════════════════════════════════════╝${NC}"
echo ""

# Load .env for unique suffix
if [ -f "${ENV_FILE}" ]; then
  source "${ENV_FILE}"
  echo "Unique suffix: ${UNIQUE_SUFFIX}"
fi

echo -e "${YELLOW}This will DELETE the resource group '${RG}' and ALL its resources.${NC}"
echo -e "${YELLOW}This action cannot be undone.${NC}"
echo ""
read -rp "Type 'yes' to confirm: " confirm
if [ "${confirm}" != "yes" ]; then
  echo "Aborted."
  exit 0
fi

echo ""
echo "Deleting resource group ${RG}..."
az group delete \
  --name "${RG}" \
  --yes \
  --no-wait

echo ""
echo -e "${GREEN}Deletion initiated (runs in background — takes 5-10 minutes).${NC}"
echo ""
echo "Also cleaning up local kind cluster..."
kind delete cluster --name spiffe-lab 2>/dev/null || echo "(kind cluster not found, skipping)"

echo ""
echo -e "${GREEN}✅ Teardown complete!${NC}"
echo ""
echo "Local cleanup:"
echo "  kubectl config delete-context cluster-a 2>/dev/null || true"
echo "  kubectl config delete-context cluster-b 2>/dev/null || true"
echo "  kubectl config delete-context kind-spiffe-lab 2>/dev/null || true"
