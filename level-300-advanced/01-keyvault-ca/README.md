# Level 300 — Module 01: Azure Key Vault as Upstream CA

## 🎯 Objectives

- Configure SPIRE Server to use Azure Key Vault as the root CA
- Understand upstream authority chains
- Rotate the Key Vault key without SPIRE downtime

---

## Why Use Key Vault as Upstream CA?

By default, SPIRE Server is its own root CA — it generates and stores its own CA key on disk. This is fine for development but problematic for enterprise:

**Default (self-signed CA):**
```
SPIRE Server (self-signed CA)
└── Signs SVIDs directly
    Problem: CA key stored on disk inside Kubernetes
    Problem: No enterprise PKI integration
    Problem: No HSM protection for CA key
```

**With Azure Key Vault UpstreamAuthority:**
```
Azure Key Vault (HSM-backed key)        ← Root of trust
└── SPIRE Server (intermediate CA)
    SPIRE generates intermediate CA cert
    Key Vault signs it (SPIRE never sees the root private key!)
    └── SPIRE signs SVIDs with intermediate CA
        ✅ Root key never leaves Key Vault
        ✅ FIPS 140-2/3 HSM protection
        ✅ Azure audit logs for every signing operation
        ✅ Integrates with your enterprise PKI
```

---

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│  Azure Key Vault                                            │
│  ┌──────────────────────────────────────────────────────┐  │
│  │  Key: spire-root-ca (RSA-4096 or EC-P256)           │  │
│  │  - HSM-backed (optional, Premium SKU)               │  │
│  │  - Never exported (non-exportable)                  │  │
│  │  - Azure Audit Log records every usage              │  │
│  └──────────────────────────────────────────────────────┘  │
│             ▲                                               │
│             │ Sign intermediate CA CSR                      │
└─────────────┼───────────────────────────────────────────────┘
              │
┌─────────────┼───────────────────────────────────────────────┐
│  SPIRE Server (in AKS)                                      │
│  ┌──────────┴───────────────────────────────────────────┐  │
│  │  UpstreamAuthority "azure_keyvault" plugin           │  │
│  │                                                      │  │
│  │  1. Generates intermediate CA key pair               │  │
│  │  2. Creates CSR for intermediate CA                  │  │
│  │  3. Sends CSR to Key Vault → gets signed cert        │  │
│  │  4. Uses intermediate CA to sign SVIDs               │  │
│  └──────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────┘
```

---

## Step 1: Create the Root CA Key in Key Vault

```bash
source ../../../scripts/.env  # Load UNIQUE_SUFFIX
KV_NAME="kv-spiffe-${UNIQUE_SUFFIX}"

# Create an EC-P256 key (or RSA-4096 for broader compatibility)
az keyvault key create \
  --vault-name "${KV_NAME}" \
  --name "spire-root-ca" \
  --kty EC \
  --curve P-256 \
  --ops sign verify \
  --protection software  # Use 'hsm' for Key Vault Premium (FIPS 140-2)

# Get the key ID (needed for SPIRE config)
KEY_ID=$(az keyvault key show \
  --vault-name "${KV_NAME}" \
  --name "spire-root-ca" \
  --query key.kid \
  -o tsv)

echo "Key ID: ${KEY_ID}"
# Format: https://<kv-name>.vault.azure.net/keys/spire-root-ca/<version>
```

---

## Step 2: Grant SPIRE Server Access to Key Vault

SPIRE Server needs to call Key Vault's `sign` and `verify` operations. Use a Managed Identity:

```bash
AKS_NAME="aks-spiffe-${UNIQUE_SUFFIX}"
RG="rg-spiffe-tutorial"

# Create a User-Assigned Managed Identity for SPIRE Server
az identity create \
  --name "id-spire-server" \
  --resource-group "${RG}"

CLIENT_ID=$(az identity show \
  --name "id-spire-server" \
  --resource-group "${RG}" \
  --query clientId -o tsv)

PRINCIPAL_ID=$(az identity show \
  --name "id-spire-server" \
  --resource-group "${RG}" \
  --query principalId -o tsv)

# Grant the identity Key Vault Crypto User role
# (can sign, verify, wrap/unwrap — cannot export or manage keys)
KV_ID=$(az keyvault show --name "${KV_NAME}" --resource-group "${RG}" --query id -o tsv)

az role assignment create \
  --role "Key Vault Crypto User" \
  --assignee-object-id "${PRINCIPAL_ID}" \
  --assignee-principal-type ServicePrincipal \
  --scope "${KV_ID}"

# Federate the Managed Identity with the SPIRE Server service account
AKS_OIDC_ISSUER=$(az aks show --name "${AKS_NAME}" --resource-group "${RG}" \
  --query oidcIssuerProfile.issuerUrl -o tsv)

az identity federated-credential create \
  --name "spire-server-federation" \
  --identity-name "id-spire-server" \
  --resource-group "${RG}" \
  --issuer "${AKS_OIDC_ISSUER}" \
  --subject "system:serviceaccount:spire-system:spire-server" \
  --audience "api://AzureADTokenExchange"
```

---

## Step 3: Configure SPIRE with Key Vault UpstreamAuthority

Update the SPIRE Helm values to use the Key Vault plugin:

```bash
# Get the Key Vault URI
KV_URI=$(az keyvault show --name "${KV_NAME}" --resource-group "${RG}" \
  --query properties.vaultUri -o tsv)

helm upgrade spire spiffe/spire \
  --namespace spire-system \
  --values k8s/helm-values-keyvault.yaml \
  --set "spire-server.upstreamAuthority.azureKeyvault.keyVaultUri=${KV_URI}" \
  --set "spire-server.upstreamAuthority.azureKeyvault.keyName=spire-root-ca" \
  --set "spire-server.serviceAccount.annotations.azure\\.workload\\.identity/client-id=${CLIENT_ID}" \
  --timeout 5m \
  --wait
```

---

## Step 4: Verify the Chain of Trust

```bash
# Fetch the trust bundle — it should now chain to Key Vault's key
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server bundle show | \
  openssl x509 -text -noout | grep -E "Subject:|Issuer:|CA:"

# Expected:
# Subject: O=SPIFFE Tutorial (SPIRE intermediate CA)
# Issuer: CN=spire-root-ca (Key Vault root CA)
# CA: TRUE

# Verify an SVID chain goes all the way to Key Vault
kubectl exec -it test-workload -n demo -- \
  /opt/spire/bin/spire-agent api fetch x509 \
    -socketPath /run/spire/sockets/agent.sock \
    -write /tmp/

# The bundle should now contain 2 certs: intermediate + root
grep -c "BEGIN CERTIFICATE" /tmp/bundle.0.pem
# Expected: 2
```

---

## Step 5: Observe Key Vault Audit Logs

Every time SPIRE requests a new intermediate CA (every 24h by default), Key Vault logs it:

```bash
# Check Key Vault audit logs in Azure Monitor
az monitor activity-log list \
  --resource-id "$(az keyvault show --name "${KV_NAME}" --query id -o tsv)" \
  --query "[?operationName.value=='Microsoft.KeyVault/vaults/keys/sign/action'].[eventTimestamp,caller]" \
  -o table
```

---

## SPIRE Config Snippet

```hcl
# In SPIRE Server config (or helm values):
UpstreamAuthority "azure_keyvault" {
  plugin_data {
    # Key Vault URI
    key_vault_uri = "https://kv-spiffe-abc123.vault.azure.net/"
    
    # The key name (not the full ID — SPIRE tracks versions automatically)
    key_name = "spire-root-ca"
    
    # Authentication — uses workload identity (Managed Identity via OIDC)
    # No credentials in config! Uses Azure Workload Identity federated token.
  }
}
```

---

## Key Vault UpstreamAuthority: What Actually Happens

```
Every 24 hours (configurable):
════════════════════════════════
1. SPIRE Server generates new EC-P256 intermediate CA key (in memory)
2. Creates a CSR: "Please sign this intermediate CA certificate"
3. Calls Key Vault CryptographyClient.signCertificate(csr)
4. Key Vault signs using HSM-backed root key
5. Returns signed intermediate CA certificate
6. SPIRE Server updates the trust bundle (new intermediate CA added)
7. All agents receive updated trust bundle
8. SPIRE continues signing SVIDs with new intermediate CA
9. After overlap period, old intermediate CA removed from bundle
```

---

## ✅ What You've Achieved

- Root CA key lives in Azure Key Vault (HSM-protected, audited)
- SPIRE Server has an intermediate CA (SPIRE never touches the root key)
- All SVIDs chain up to your Key Vault root
- Key rotation is automated and zero-downtime

---

## ▶️ Next: [Module 02 — OIDC Federation](../02-oidc-federation/README.md)
