#!/usr/bin/env bash
# scripts/check-prereqs.sh — Verify prerequisites for all tutorial levels
# Source this from any level's directory

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'

errors=0; warnings=0
PASS="✅"; FAIL="❌"; WARN="⚠️ "

check() {
  local cmd=$1 install_hint=$2
  if command -v "${cmd}" &>/dev/null; then
    local ver; ver=$(${cmd} --version 2>/dev/null | head -1 || ${cmd} version --short 2>/dev/null | head -1 || echo "found")
    echo -e "${PASS} ${GREEN}${cmd}${NC}: ${ver}"
  else
    echo -e "${FAIL} ${RED}${cmd} not found${NC} — ${install_hint}"
    ((errors++)) || true
  fi
}

warn_check() {
  local cmd=$1 install_hint=$2
  if command -v "${cmd}" &>/dev/null; then
    local ver; ver=$(${cmd} --version 2>/dev/null | head -1 || echo "found")
    echo -e "${PASS} ${GREEN}${cmd}${NC}: ${ver}"
  else
    echo -e "${WARN} ${YELLOW}${cmd} not found${NC} (optional) — ${install_hint}"
    ((warnings++)) || true
  fi
}

echo -e "${BLUE}Level 100 (Local):${NC}"
check "docker" "https://docs.docker.com/get-docker/"
check "kind" "https://kind.sigs.k8s.io/docs/user/quick-start/"
check "kubectl" "https://kubernetes.io/docs/tasks/tools/"
warn_check "openssl" "brew install openssl / apt install openssl"

echo ""
echo -e "${BLUE}Level 200+ (Azure):${NC}"
warn_check "az" "https://learn.microsoft.com/en-us/cli/azure/install-azure-cli"
warn_check "helm" "https://helm.sh/docs/intro/install/"
warn_check "terraform" "https://developer.hashicorp.com/terraform/install"

if command -v az &>/dev/null; then
  if az account show &>/dev/null; then
    acct=$(az account show --query name -o tsv 2>/dev/null)
    echo -e "   ${GREEN}↳ Logged in: ${acct}${NC}"
  else
    echo -e "   ${WARN} Not logged in — run: ${BLUE}az login${NC}"
    ((warnings++)) || true
  fi
fi

echo ""
if [ "$errors" -eq 0 ]; then
  echo -e "${PASS} ${GREEN}Prerequisites OK!${NC} (${warnings} optional items missing)"
else
  echo -e "${FAIL} ${RED}${errors} required prerequisite(s) missing.${NC}"
  exit 1
fi
