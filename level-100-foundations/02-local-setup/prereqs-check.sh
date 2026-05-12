#!/usr/bin/env bash
# prereqs-check.sh — Verify all prerequisites for Level 100 local setup
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
PASS="✅"; FAIL="❌"; WARN="⚠️ "

echo -e "${BLUE}╔══════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   SPIFFE/SPIRE Tutorial — Prerequisites Check    ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════════════╝${NC}"
echo ""

errors=0
warnings=0

check_command() {
  local cmd=$1 min_version=$2 name=$3
  if command -v "$cmd" &>/dev/null; then
    local version
    version=$(${cmd} version --short 2>/dev/null || ${cmd} --version 2>/dev/null | head -1 || echo "unknown")
    echo -e "${PASS} ${GREEN}${name}${NC} found: ${version}"
  else
    echo -e "${FAIL} ${RED}${name} not found${NC} — install: ${min_version}"
    ((errors++)) || true
  fi
}

check_docker() {
  if command -v docker &>/dev/null; then
    if docker info &>/dev/null; then
      local version
      version=$(docker --version 2>/dev/null | head -1)
      echo -e "${PASS} ${GREEN}Docker${NC} running: ${version}"
    else
      echo -e "${FAIL} ${RED}Docker is installed but not running${NC} — start Docker Desktop"
      ((errors++)) || true
    fi
  else
    echo -e "${FAIL} ${RED}Docker not found${NC} — install Docker Desktop from https://docker.com"
    ((errors++)) || true
  fi
}

check_kind() {
  if command -v kind &>/dev/null; then
    local version
    version=$(kind --version 2>/dev/null | head -1)
    echo -e "${PASS} ${GREEN}kind${NC} found: ${version}"
  else
    echo -e "${FAIL} ${RED}kind not found${NC} — install: https://kind.sigs.k8s.io/docs/user/quick-start/#installation"
    ((errors++)) || true
  fi
}

check_kubectl() {
  if command -v kubectl &>/dev/null; then
    local version
    version=$(kubectl version --client --short 2>/dev/null | head -1)
    echo -e "${PASS} ${GREEN}kubectl${NC} found: ${version}"
  else
    echo -e "${FAIL} ${RED}kubectl not found${NC} — install: https://kubernetes.io/docs/tasks/tools/"
    ((errors++)) || true
  fi
}

check_openssl() {
  if command -v openssl &>/dev/null; then
    local version
    version=$(openssl version 2>/dev/null | head -1)
    echo -e "${PASS} ${GREEN}openssl${NC} found: ${version}"
  else
    echo -e "${WARN} ${YELLOW}openssl not found${NC} — needed for cert inspection labs (optional)"
    ((warnings++)) || true
  fi
}

check_python3() {
  if command -v python3 &>/dev/null; then
    local version
    version=$(python3 --version 2>/dev/null)
    echo -e "${PASS} ${GREEN}python3${NC} found: ${version}"
  else
    echo -e "${WARN} ${YELLOW}python3 not found${NC} — needed for JWT decoding exercises (optional)"
    ((warnings++)) || true
  fi
}

check_azure_cli() {
  if command -v az &>/dev/null; then
    local version
    version=$(az --version 2>/dev/null | head -1)
    echo -e "${PASS} ${GREEN}Azure CLI${NC} found: ${version}"
    if az account show &>/dev/null; then
      local account
      account=$(az account show --query name -o tsv 2>/dev/null)
      echo -e "   ${GREEN}  └─ Logged in to:${NC} ${account}"
    else
      echo -e "   ${WARN}  └─ Not logged in — run: az login (needed for Level 200+)"
    fi
  else
    echo -e "${WARN} ${YELLOW}Azure CLI not found${NC} — needed for Level 200+ (skip for now)"
    ((warnings++)) || true
  fi
}

check_helm() {
  if command -v helm &>/dev/null; then
    local version
    version=$(helm version --short 2>/dev/null | head -1)
    echo -e "${PASS} ${GREEN}Helm${NC} found: ${version}"
  else
    echo -e "${WARN} ${YELLOW}Helm not found${NC} — needed for Level 200+ (skip for now)"
    ((warnings++)) || true
  fi
}

echo -e "${BLUE}Checking Level 100 requirements:${NC}"
echo "────────────────────────────────"
check_docker
check_kind
check_kubectl
check_openssl
check_python3

echo ""
echo -e "${BLUE}Checking Level 200+ requirements (Azure):${NC}"
echo "──────────────────────────────────────────"
check_azure_cli
check_helm

# Check available memory
echo ""
echo -e "${BLUE}System resources:${NC}"
echo "──────────────────"
if command -v free &>/dev/null; then
  total_mem=$(free -g | awk '/^Mem:/{print $2}')
  if [ "${total_mem}" -ge 8 ]; then
    echo -e "${PASS} ${GREEN}RAM${NC}: ${total_mem}GB (sufficient)"
  else
    echo -e "${WARN} ${YELLOW}RAM${NC}: ${total_mem}GB (8GB+ recommended for smooth operation)"
    ((warnings++)) || true
  fi
elif [[ "$(uname)" == "Darwin" ]]; then
  total_mem=$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))
  if [ "${total_mem}" -ge 8 ]; then
    echo -e "${PASS} ${GREEN}RAM${NC}: ${total_mem}GB (sufficient)"
  else
    echo -e "${WARN} ${YELLOW}RAM${NC}: ${total_mem}GB (8GB+ recommended)"
    ((warnings++)) || true
  fi
fi

echo ""
echo "════════════════════════════════"
if [ "$errors" -eq 0 ]; then
  echo -e "${PASS} ${GREEN}All required dependencies are satisfied!${NC}"
  if [ "$warnings" -gt 0 ]; then
    echo -e "${WARN} ${YELLOW}${warnings} optional dependency(ies) missing — OK for Level 100${NC}"
  fi
  echo ""
  echo -e "You're ready to start! Run: ${BLUE}./install-spire-local.sh${NC}"
else
  echo -e "${FAIL} ${RED}${errors} required dependency(ies) missing${NC}"
  echo -e "Please install the missing tools before continuing."
  exit 1
fi
