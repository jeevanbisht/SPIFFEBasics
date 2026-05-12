# Level 300 — Module 02: SPIFFE OIDC → Azure AD (Zero-Secret Cloud Access)

## 🎯 Objectives

- Enable the SPIRE OIDC Discovery Provider
- Configure Azure AD to trust SPIRE as an OIDC issuer
- Allow workloads to exchange their SPIFFE SVID for Azure access tokens
- Access Azure services (Storage, Key Vault, etc.) with NO secrets or Managed Identities

---

## The Problem This Solves

**Traditional approach — "just use Managed Identity":**
```
Pod needs to access Azure Blob Storage
  → Assign Managed Identity to node pool
  → Grant MSI access to storage
  Problem: All pods on all nodes get the same MSI!
  Problem: One compromised pod = access to storage for everyone
  Problem: Doesn't work in multi-cloud or hybrid scenarios
```

**SPIFFE OIDC Federation approach:**
```
Pod has SPIFFE ID: spiffe://prod.example.com/ns/payments/sa/checkout
  → SPIRE OIDC provider issues JWT-SVID for the pod
  → Azure AD trusts SPIRE as an OIDC issuer
  → Pod exchanges SPIFFE JWT for Azure access token
  → Token has specific scopes for specific resources
  ✅ Per-workload granularity (not per-node)
  ✅ No Managed Identity assignment needed
  ✅ Works across clouds (SPIFFE ID is cloud-agnostic)
  ✅ Audit trail shows exact workload identity
```

---

## Architecture

```
┌────────────────────────────────────────────────────────────┐
│  Pod: checkout (ns=payments, sa=checkout)                  │
│                                                            │
│  1. Gets JWT-SVID from SPIRE Agent                         │
│     sub: "spiffe://prod.example.com/ns/payments/sa/checkout"│
│                                                            │
│  2. Calls Azure AD token endpoint:                         │
│     POST https://login.microsoftonline.com/<tenant>/oauth2  │
│     grant_type: urn:ietf:params:oauth:grant-type:jwt-bearer │
│     assertion: <JWT-SVID>                                   │
│     requested_token_use: on_behalf_of                       │
└────────────────────────────────────────────────────────────┘
                      │
                      ▼
┌────────────────────────────────────────────────────────────┐
│  Azure AD (Entra ID)                                       │
│                                                            │
│  Federated Identity Credential configured:                 │
│  - Issuer: https://spire.prod.example.com/oidc/            │
│  - Subject: spiffe://prod.example.com/ns/payments/sa/checkout│
│  - Audience: api://AzureADTokenExchange                    │
│                                                            │
│  Validates the JWT-SVID via SPIRE's OIDC discovery doc     │
│  Returns Azure access token with requested scopes          │
└────────────────────────────────────────────────────────────┘
                      │
                      ▼
┌────────────────────────────────────────────────────────────┐
│  Pod uses Azure access token to call Azure Blob Storage     │
│  → Storage verifies token with Azure AD                    │
│  → Request authorized based on RBAC assignment             │
│  ✅ No passwords, no Managed Identity, no secrets          │
└────────────────────────────────────────────────────────────┘
```

---

## Step 1: Enable SPIRE OIDC Discovery Provider

The OIDC Discovery Provider is a component that runs alongside SPIRE Server and exposes:
- `/.well-known/openid-configuration` — OIDC discovery document
- `/keys` — JWKS (JSON Web Key Set) for validating JWTs

```bash
source ../../../scripts/.env
AKS_NAME="aks-spiffe-${UNIQUE_SUFFIX}"
RG="rg-spiffe-tutorial"

# Get the AKS OIDC issuer (we'll use AKS's built-in OIDC endpoint for the OIDC provider)
# Alternatively, deploy SPIRE's own OIDC provider with a public endpoint
AKS_OIDC_ISSUER=$(az aks show --name "${AKS_NAME}" --resource-group "${RG}" \
  --query oidcIssuerProfile.issuerUrl -o tsv)

echo "AKS OIDC Issuer: ${AKS_OIDC_ISSUER}"

# Update SPIRE Helm values to enable the OIDC Discovery Provider
helm upgrade spire spiffe/spire \
  --namespace spire-system \
  --values k8s/helm-values-oidc.yaml \
  --set "spiffe-oidc-discovery-provider.config.domains[0]=spire-oidc.${AKS_OIDC_ISSUER#https://}" \
  --reuse-values \
  --timeout 5m \
  --wait

# Verify the OIDC provider is running
kubectl -n spire-system get pods -l app=spiffe-oidc-discovery-provider
```

---

## Step 2: Get the OIDC Issuer URL

```bash
# Get the SPIRE OIDC provider's public URL
# (For AKS-hosted OIDC, this uses the AKS managed OIDC issuer)
SPIRE_OIDC_ISSUER="${AKS_OIDC_ISSUER}"

# Verify the OIDC discovery document is accessible
curl -s "${SPIRE_OIDC_ISSUER}/.well-known/openid-configuration" | python3 -m json.tool

# Verify the JWKS endpoint
JWKS_URI=$(curl -s "${SPIRE_OIDC_ISSUER}/.well-known/openid-configuration" | \
  python3 -c "import json,sys; print(json.load(sys.stdin)['jwks_uri'])")
curl -s "${JWKS_URI}" | python3 -m json.tool
```

---

## Step 3: Create Azure AD App Registration and Federated Credential

```bash
# Get your Azure AD tenant ID
TENANT_ID=$(az account show --query tenantId -o tsv)

# Create an App Registration for the checkout service
APP_ID=$(az ad app create \
  --display-name "spiffe-checkout-service" \
  --query appId -o tsv)

echo "App ID: ${APP_ID}"

# Create a service principal
SP_OBJECT_ID=$(az ad sp create --id "${APP_ID}" --query id -o tsv)

# Add a federated identity credential
# This says: "Trust JWT tokens from SPIRE where subject = checkout SPIFFE ID"
az ad app federated-credential create \
  --id "${APP_ID}" \
  --parameters "{
    \"name\": \"spiffe-checkout-credential\",
    \"issuer\": \"${SPIRE_OIDC_ISSUER}\",
    \"subject\": \"spiffe://prod.spiffe-tutorial.io/ns/demo/sa/frontend\",
    \"description\": \"SPIFFE workload identity for checkout service\",
    \"audiences\": [\"api://AzureADTokenExchange\"]
  }"

echo "Federated credential created!"
echo "APP_ID=${APP_ID}" >> ../../../scripts/.env
echo "TENANT_ID=${TENANT_ID}" >> ../../../scripts/.env
```

---

## Step 4: Grant the App Registration Access to Azure Resources

```bash
# Example: Grant access to Azure Blob Storage
STORAGE_ACCOUNT="stspiffe${UNIQUE_SUFFIX}"

# Create a storage account (if not exists)
az storage account create \
  --name "${STORAGE_ACCOUNT}" \
  --resource-group "${RG}" \
  --sku Standard_LRS

STORAGE_ID=$(az storage account show --name "${STORAGE_ACCOUNT}" \
  --resource-group "${RG}" --query id -o tsv)

# Grant the service principal "Storage Blob Data Reader" role
az role assignment create \
  --role "Storage Blob Data Reader" \
  --assignee "${SP_OBJECT_ID}" \
  --scope "${STORAGE_ID}"
```

---

## Step 5: Update Demo App to Use OIDC Token Exchange

```javascript
// Example: exchanging a SPIFFE JWT-SVID for an Azure token
const { JWTSource } = require('@spiffe/spiffe-workload-api');
const { ClientAssertionCredential } = require('@azure/identity');

// Get JWT-SVID from SPIRE
const jwtSource = await JWTSource.create({ socketPath: '/run/spire/sockets/agent.sock' });

// ClientAssertionCredential calls Azure AD with the SPIFFE JWT as client assertion
const credential = new ClientAssertionCredential(
  process.env.AZURE_TENANT_ID,
  process.env.AZURE_CLIENT_ID,  // App Registration's client ID
  async () => {
    // Fetch a fresh JWT-SVID each time Azure needs a token
    const jwt = await jwtSource.fetchJWTSVID({
      audience: 'api://AzureADTokenExchange'
    });
    return jwt.token;
  }
);

// Use the credential to access Azure services — no passwords!
const { BlobServiceClient } = require('@azure/storage-blob');
const blobClient = new BlobServiceClient(
  `https://${STORAGE_ACCOUNT}.blob.core.windows.net`,
  credential  // ← Uses SPIFFE identity, no managed identity, no secrets
);
```

---

## Step 6: Test the End-to-End Flow

```bash
# Deploy the demo workload with OIDC exchange capability
kubectl apply -f k8s/oidc-demo.yaml

# Exec into the pod and try accessing Azure Storage
FRONTEND_POD=$(kubectl -n demo get pod -l app=frontend -o name | head -1)
kubectl -n demo exec -it "${FRONTEND_POD}" -- \
  node test-azure-access.js

# Expected output:
# ✅ Got SPIFFE JWT-SVID: spiffe://prod.spiffe-tutorial.io/ns/demo/sa/frontend
# ✅ Exchanged for Azure access token (expires in 3600s)
# ✅ Listed blobs in storage container: [...]
```

---

## The Full Token Exchange Flow

```
1. Pod calls SPIRE Agent Workload API
   → Requests JWT-SVID for audience "api://AzureADTokenExchange"
   → Gets JWT signed by SPIRE, valid for 5 minutes

2. Pod sends to Azure AD:
   POST /oauth2/v2.0/token
   client_id:     <App Registration client ID>
   client_assertion_type: urn:ietf:params:oauth:client-assertion-type:jwt-bearer
   client_assertion: <SPIFFE JWT-SVID>
   grant_type:    client_credentials
   scope:         https://storage.azure.com/.default

3. Azure AD validates:
   - Downloads JWKS from SPIRE OIDC endpoint
   - Verifies JWT signature using SPIRE's public key
   - Checks issuer matches federated credential
   - Checks subject (SPIFFE ID) matches federated credential
   - Issues Azure access token

4. Pod uses Azure access token to call Storage API
   → Storage validates token with Azure AD
   → Returns data per RBAC assignment
```

---

## ✅ What You've Achieved

- Workloads access Azure services with **zero secrets**
- Identity is based on SPIFFE workload identity (per-workload, not per-node)
- Azure AD validates tokens using SPIRE as the OIDC issuer
- Works across clouds (same pattern works for AWS, GCP)

---

## ▶️ Next: [Module 03 — Multi-Cluster Federation](../03-multi-cluster/README.md)
