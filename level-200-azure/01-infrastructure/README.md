# Level 200 — Module 01: Azure Infrastructure

## 🎯 Objectives

- Provision an AKS cluster optimized for SPIRE
- Create Azure Container Registry for custom workload images
- Create Azure Key Vault (pre-provisioned for Level 300)
- Configure workload identity on AKS

We provide both **Bicep** (recommended for Azure-native) and **Terraform** (for multi-cloud learners).

---

## Option A: Deploy with Bicep (Recommended)

```bash
cd bicep/

# 1. Set your variables
export LOCATION="eastus"
export RG="rg-spiffe-tutorial"
export UNIQUE_SUFFIX=$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom 2>/dev/null | head -c6 || echo "abc123")

echo "Unique suffix: ${UNIQUE_SUFFIX}"
echo "Save this — you'll need it throughout the tutorial"
echo "UNIQUE_SUFFIX=${UNIQUE_SUFFIX}" > ../../../scripts/.env

# 2. Create resource group
az group create --name "${RG}" --location "${LOCATION}"

# 3. Deploy all resources
az deployment group create \
  --resource-group "${RG}" \
  --template-file main.bicep \
  --parameters uniqueSuffix="${UNIQUE_SUFFIX}" location="${LOCATION}" \
  --name "spiffe-tutorial-deploy"

# 4. Get AKS credentials
az aks get-credentials \
  --resource-group "${RG}" \
  --name "aks-spiffe-${UNIQUE_SUFFIX}" \
  --overwrite-existing

# 5. Verify cluster is accessible
kubectl get nodes
```

---

## Option B: Deploy with Terraform

```bash
cd terraform/

# Initialize
terraform init

# Plan
terraform plan -var="unique_suffix=${UNIQUE_SUFFIX}" -var="location=${LOCATION}"

# Apply
terraform apply -var="unique_suffix=${UNIQUE_SUFFIX}" -var="location=${LOCATION}"

# Get kubeconfig
az aks get-credentials \
  --resource-group "rg-spiffe-tutorial" \
  --name "aks-spiffe-${UNIQUE_SUFFIX}"
```

---

## What Gets Deployed

### AKS Cluster Configuration

| Setting | Value | Why |
|---------|-------|-----|
| Node count | 3 | HA for SPIRE components |
| VM size | Standard_B2s | Cost-efficient for tutorial |
| OIDC Issuer | Enabled | Required for SPIRE's OIDC provider (L300) |
| Workload Identity | Enabled | Required for Azure AD federation (L300) |
| Network plugin | Azure CNI | Better pod isolation |
| Node pool OS disk | Managed Premium | SPIRE needs reliable disk I/O |

### Key Vault

Azure Key Vault is provisioned now (even though we use it in Level 300) because:
- Key Vault names must be globally unique
- Provisioning is idempotent — no cost until you store secrets

---

## Post-Deployment Verification

```bash
# Verify AKS node pool is ready
kubectl get nodes -o wide

# Verify workload identity is configured
az aks show \
  --resource-group "rg-spiffe-tutorial" \
  --name "aks-spiffe-${UNIQUE_SUFFIX}" \
  --query "{oidcIssuerUrl: oidcIssuerProfile.issuerUrl, workloadIdentity: securityProfile.workloadIdentity}" \
  -o json

# Verify Key Vault
az keyvault show \
  --resource-group "rg-spiffe-tutorial" \
  --name "kv-spiffe-${UNIQUE_SUFFIX}" \
  --query "{name: name, uri: properties.vaultUri}" \
  -o json

# Verify ACR
az acr show \
  --resource-group "rg-spiffe-tutorial" \
  --name "acrspiffe${UNIQUE_SUFFIX}" \
  --query loginServer \
  -o tsv
```

---

## Cleanup

```bash
# Stop cluster (saves cost, preserves data)
az aks stop --name "aks-spiffe-${UNIQUE_SUFFIX}" --resource-group "rg-spiffe-tutorial"

# Full cleanup (delete everything)
az group delete --name "rg-spiffe-tutorial" --yes --no-wait
```

---

## ▶️ Next: [Module 02 — SPIRE on AKS](../02-spire-aks/README.md)
