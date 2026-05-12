#!/usr/bin/env bash
# install-spire-local.sh — Deploy SPIRE Server + Agent on a local kind cluster
set -euo pipefail

BLUE='\033[0;34m'; GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'
SPIRE_VERSION="1.9.6"
TRUST_DOMAIN="example.org"
CLUSTER_NAME="spiffe-lab"

log()   { echo -e "${BLUE}[SPIRE]${NC} $*"; }
ok()    { echo -e "${GREEN}[OK]${NC} $*"; }
error() { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

log "╔══════════════════════════════════════════════════╗"
log "║   Installing SPIRE ${SPIRE_VERSION} on kind cluster          ║"
log "╚══════════════════════════════════════════════════╝"

# Verify we're on the right cluster
CURRENT_CONTEXT=$(kubectl config current-context 2>/dev/null || echo "")
if [[ "${CURRENT_CONTEXT}" != "kind-${CLUSTER_NAME}" ]]; then
  log "Switching to kind-${CLUSTER_NAME} context..."
  kubectl config use-context "kind-${CLUSTER_NAME}" || \
    error "kind cluster '${CLUSTER_NAME}' not found. Run: kind create cluster --name ${CLUSTER_NAME} --config kind-config.yaml"
fi

log "Step 1/6: Creating SPIRE namespace..."
kubectl apply -f spire/k8s/namespace.yaml
ok "Namespace created"

log "Step 2/6: Creating SPIRE Server RBAC and ConfigMap..."
kubectl apply -f spire/k8s/server-service-account.yaml
kubectl apply -f spire/k8s/server-cluster-role.yaml
kubectl apply -f spire/k8s/server-configmap.yaml
ok "Server RBAC and ConfigMap created"

log "Step 3/6: Deploying SPIRE Server..."
kubectl apply -f spire/k8s/server-statefulset.yaml
kubectl apply -f spire/k8s/server-service.yaml
kubectl -n spire rollout status statefulset/spire-server --timeout=120s
ok "SPIRE Server is ready"

log "Step 4/6: Creating SPIRE Agent RBAC and ConfigMap..."
kubectl apply -f spire/k8s/agent-service-account.yaml
kubectl apply -f spire/k8s/agent-cluster-role.yaml
kubectl apply -f spire/k8s/agent-configmap.yaml
ok "Agent RBAC and ConfigMap created"

log "Step 5/6: Deploying SPIRE Agent (DaemonSet)..."
kubectl apply -f spire/k8s/agent-daemonset.yaml
kubectl -n spire rollout status daemonset/spire-agent --timeout=120s
ok "SPIRE Agent is ready"

log "Step 6/6: Verifying health..."
sleep 5
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server healthcheck && ok "Server health: OK"
AGENT_POD=$(kubectl -n spire get pod -l app=spire-agent -o name | head -1)
kubectl -n spire exec -it "${AGENT_POD}" -- \
  /opt/spire/bin/spire-agent healthcheck && ok "Agent health: OK"

log "══════════════════════════════════════════════════"
ok "SPIRE is installed and running!"
log ""
log "Trust Domain: spiffe://${TRUST_DOMAIN}"
log ""
log "Next steps:"
log "  1. kubectl -n spire exec -it spire-server-0 -- /opt/spire/bin/spire-server agent list"
log "  2. kubectl -n spire exec -it spire-server-0 -- /opt/spire/bin/spire-server bundle show"
log "  3. Continue to README.md Step 5 to register a workload"
