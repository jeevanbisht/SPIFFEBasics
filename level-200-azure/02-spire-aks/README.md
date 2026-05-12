# Level 200 — Module 02: SPIRE on AKS

## 🎯 Objectives

- Deploy SPIRE Server and Agent on AKS using Helm
- Configure the `k8s_psat` node attestor (production-grade)
- Use Azure Disk as persistent storage for SPIRE Server
- Configure health checks, resource limits, and RBAC

---

## Why Helm for AKS?

On AKS we use the [official SPIRE Helm chart](https://artifacthub.io/packages/helm/spiffe/spire) because:
- Handles complex Kubernetes RBAC automatically
- Manages SPIRE Server ↔ Agent configuration as a pair
- Supports all common node attestors including `k8s_psat`
- Makes upgrades predictable

---

## Step 1: Add the SPIFFE Helm Repository

```bash
helm repo add spiffe https://spiffe.github.io/helm-charts-hardened/
helm repo update
helm search repo spiffe/spire --versions | head -5
```

---

## Step 2: Create the SPIRE Namespace

```bash
kubectl create namespace spire-system --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace spire-server --dry-run=client -o yaml | kubectl apply -f -
```

---

## Step 3: Get Your AKS Cluster Details

```bash
# These values go into the Helm values file
source ../../../scripts/.env  # Load UNIQUE_SUFFIX

export AKS_NAME="aks-spiffe-${UNIQUE_SUFFIX}"
export RG="rg-spiffe-tutorial"

# Get the OIDC issuer URL (needed for k8s_psat attestor)
export OIDC_ISSUER=$(az aks show \
  --name "${AKS_NAME}" \
  --resource-group "${RG}" \
  --query oidcIssuerProfile.issuerUrl \
  -o tsv)

echo "OIDC Issuer: ${OIDC_ISSUER}"
echo "Cluster Name: ${AKS_NAME}"
```

---

## Step 4: Review and Customize Helm Values

The `helm-values.yaml` file in this directory configures SPIRE. Key settings:

```yaml
# Key configuration points (see helm-values.yaml for full config):
global:
  spire:
    trustDomain: "prod.spiffe-tutorial.io"  # Your trust domain
    clusterName: "aks-spiffe-prod"

spire-server:
  # CA configuration
  ca_subject:
    country: ["US"]
    organization: ["SPIFFE Tutorial"]
  
  # Node attestation — k8s_psat for AKS
  nodeAttestor:
    k8sPsat:
      enabled: true
      clusters:
        - name: "aks-spiffe-prod"
          serviceAccountAllowList:
            - "spire-system:spire-agent"
```

---

## Step 5: Deploy SPIRE with Helm

```bash
# Substitute your actual values
helm upgrade --install spire spiffe/spire \
  --namespace spire-system \
  --values k8s/helm-values.yaml \
  --set "global.spire.clusterName=${AKS_NAME}" \
  --set "spire-server.nodeAttestor.k8sPsat.clusters[0].name=${AKS_NAME}" \
  --timeout 5m \
  --wait

# Watch the rollout
kubectl -n spire-system get pods -w
```

---

## Step 6: Verify SPIRE is Healthy

```bash
# All pods should be Running
kubectl -n spire-system get pods
# Expected:
# spire-agent-xxxxx             1/1 Running  (one per node)
# spire-agent-xxxxx             1/1 Running
# spire-agent-xxxxx             1/1 Running
# spire-server-0                1/1 Running

# Server health check
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server healthcheck
# Server is healthy.

# Check attested nodes — you should see one per AKS node
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server agent list

# Check the trust bundle was generated
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server bundle show | \
  openssl x509 -text -noout | grep -E "Subject:|Not Before|Not After"
```

---

## Step 7: Understand the k8s_psat Attestation Flow on AKS

When SPIRE Agent starts on an AKS node:

```
1. Kubelet provides a projected service account token to the agent pod
   (audience: "spire-server", 2-hour expiry)

2. SPIRE Agent sends this token to SPIRE Server

3. SPIRE Server calls the AKS TokenReview API:
   POST /apis/authentication.k8s.io/v1/tokenreviews
   Body: { "spec": { "token": "<projected_token>", "audiences": ["spire-server"] } }

4. AKS API server validates the token and returns:
   { "status": { "authenticated": true, 
                 "user": { "username": "system:serviceaccount:spire-system:spire-agent" }
                 "extra": { "authentication.kubernetes.io/node-name": ["aks-nodepool1-12345-vmss0000XX"] }
               }
   }

5. SPIRE Server verifies:
   - Service account matches allow list (spire-system:spire-agent)
   - Extracts node name from response
   - Issues agent SVID: spiffe://prod.spiffe-tutorial.io/spire/agent/k8s_psat/aks-spiffe-prod/<node-uid>

6. Agent stores its SVID and establishes mTLS connection to Server
```

---

## Step 8: Production Configuration Notes

### Storage Class for SPIRE Server

SPIRE Server uses a StatefulSet with a PVC for its SQLite database. On AKS, use Azure Disk:

```bash
# Verify the storage class
kubectl get storageclass
# managed-csi or managed-premium are good choices

# Check SPIRE Server's PVC
kubectl -n spire-system get pvc
```

### High Availability

For production, SPIRE Server supports HA mode with a shared PostgreSQL database:

```yaml
# In helm-values.yaml for HA (requires PostgreSQL):
spire-server:
  replicaCount: 3
  dataStore:
    sql:
      databaseType: postgres
      connectionString: "host=... dbname=spire user=spire sslmode=require"
```

> For this tutorial, we use the default single-replica + SQLite configuration.

### SPIRE Agent Resource Limits

SPIRE Agents run on every node and should be sized appropriately:

```yaml
# Good starting point for AKS:
spire-agent:
  resources:
    requests:
      cpu: 50m
      memory: 64Mi
    limits:
      cpu: 200m
      memory: 256Mi
```

---

## Step 9: Upgrade SPIRE

```bash
helm repo update
helm upgrade spire spiffe/spire \
  --namespace spire-system \
  --values k8s/helm-values.yaml \
  --reuse-values \
  --timeout 5m

# SPIRE supports zero-downtime agent upgrades (agents are stateless)
# Server upgrades require a brief maintenance window for SQLite migrations
```

---

## ▶️ Next: [Module 03 — mTLS Demo App](../03-mtls-demo/README.md)
