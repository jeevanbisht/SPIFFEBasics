# Level 300 — Module 03: Multi-Cluster Federation

## 🎯 Objectives

- Set up two AKS clusters with separate SPIRE deployments
- Configure SPIFFE federation between the clusters
- Allow workloads in Cluster A to authenticate to services in Cluster B
- Understand trust bundle exchange and refresh

---

## What is SPIFFE Federation?

Federation allows workloads in different **trust domains** to verify each other's SVIDs.

```
Without Federation:
──────────────────
Cluster A (trust domain: prod.cluster-a.io)
  Service A presents SVID: spiffe://prod.cluster-a.io/ns/app/sa/frontend
                                                          │
Cluster B (trust domain: prod.cluster-b.io)              │
  Service B receives SVID from A                          │
  Service B's trust bundle is for cluster-b.io only      │
  ❌ Cannot verify — different trust domain!

With Federation:
────────────────
Cluster B is configured to trust cluster-a.io
  Cluster B has cluster-a.io's trust bundle
  ✅ Can verify spiffe://prod.cluster-a.io/...
  ✅ mTLS works across clusters!
```

---

## Use Cases

1. **Multi-region deployment** — services in east-us talk to services in west-eu
2. **Blue/green cluster migration** — new cluster needs to trust old cluster's workloads
3. **Multi-tenant platform** — different teams have isolated trust domains but need to collaborate
4. **Hybrid cloud** — on-prem SPIRE federation with Azure AKS SPIRE

---

## Architecture

```
┌──────────────────────────────┐    SPIFFE Federation    ┌──────────────────────────────┐
│  Cluster A                   │◄───────────────────────►│  Cluster B                   │
│  Trust Domain: cluster-a.io  │   Bundle Exchange       │  Trust Domain: cluster-b.io  │
│                              │   (HTTPS, mTLS)         │                              │
│  SPIRE Server A              │                         │  SPIRE Server B              │
│  └─ Bundle Endpoint:         │                         │  └─ Bundle Endpoint:         │
│     https://spire-a/bundle   │                         │     https://spire-b/bundle   │
│                              │                         │                              │
│  Service A                   │──────mTLS──────────────►│  Service B                   │
│  spiffe://cluster-a.io/...   │   presents SVID         │  verifies using A's bundle   │
└──────────────────────────────┘                         └──────────────────────────────┘
```

---

## Step 1: Deploy Second AKS Cluster

```bash
source ../../../scripts/.env
RG="rg-spiffe-tutorial"
LOCATION="eastus"

# Deploy second cluster (smaller for tutorial)
az aks create \
  --resource-group "${RG}" \
  --name "aks-spiffe-cluster-b-${UNIQUE_SUFFIX}" \
  --node-count 2 \
  --node-vm-size Standard_B2s \
  --oidc-issuer-enabled \
  --enable-workload-identity \
  --generate-ssh-keys \
  --no-wait

echo "Second cluster creation initiated (runs in background ~5 min)"
```

---

## Step 2: Deploy SPIRE on Cluster B with Different Trust Domain

```bash
# Get credentials for cluster B
az aks get-credentials \
  --resource-group "${RG}" \
  --name "aks-spiffe-cluster-b-${UNIQUE_SUFFIX}" \
  --context cluster-b

# Deploy SPIRE on cluster B with a different trust domain
helm upgrade --install spire spiffe/spire \
  --kube-context cluster-b \
  --namespace spire-system \
  --create-namespace \
  --values cluster-b/helm-values-cluster-b.yaml \
  --timeout 5m \
  --wait
```

---

## Step 3: Configure Federation

Both SPIRE Servers need to know about each other's bundle endpoints.

### On Cluster A: Configure to trust Cluster B

```bash
kubectl --context cluster-a -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server federation create \
    -trustDomain "prod.cluster-b.io" \
    -bundleEndpointURL "https://spire-server.spire-system.svc.cluster.local:8443" \
    -bundleEndpointProfile "https_spiffe" \
    -endpointSPIFFEID "spiffe://prod.cluster-b.io/spire/server"
```

### On Cluster B: Configure to trust Cluster A

```bash
kubectl --context cluster-b -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server federation create \
    -trustDomain "prod.cluster-a.io" \
    -bundleEndpointURL "https://spire-server.spire-system.svc.cluster.local:8443" \
    -bundleEndpointProfile "https_spiffe" \
    -endpointSPIFFEID "spiffe://prod.cluster-a.io/spire/server"
```

> **Note:** In a real deployment, the bundle endpoint URL must be accessible from the other cluster. For AKS clusters in different VNets, use Azure Private Link or expose via an internal load balancer.

---

## Step 4: Verify Federation

```bash
# On Cluster A — list federated bundles
kubectl --context cluster-a -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server federation list

# Expected:
# Trust Domain        : prod.cluster-b.io
# Bundle Endpoint URL : https://...
# Bundle Endpoint Profile: https_spiffe
# Refresh Hint        : 5m0s (auto-refreshed every 5 minutes)

# Fetch the federated bundle for cluster-b
kubectl --context cluster-a -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server bundle show -id spiffe://prod.cluster-b.io

# Check that agents received the federated bundle
kubectl --context cluster-a exec -it test-workload -- \
  /opt/spire/bin/spire-agent api fetch x509 \
    -socketPath /run/spire/sockets/agent.sock 2>&1 | grep "CA #"
# You should see CAs from BOTH trust domains
```

---

## Step 5: Cross-Cluster mTLS

Deploy a cross-cluster service call test:

```bash
# Deploy service in Cluster A that calls service in Cluster B
# The service in A uses mTLS and verifies B's SPIFFE ID (different trust domain!)
kubectl --context cluster-a apply -f cross-cluster-demo/cluster-a-client.yaml
kubectl --context cluster-b apply -f cross-cluster-demo/cluster-b-server.yaml
```

Key code difference from same-cluster mTLS — the trust bundle lookup:

```javascript
// Same-cluster: verify against our own trust domain
const bundle = x509Source.bundles.get('prod.cluster-a.io');

// Cross-cluster: verify against the FEDERATED trust domain
const federatedBundle = x509Source.bundles.get('prod.cluster-b.io');
// ← This bundle was automatically distributed to our workload by SPIRE Agent!
// No manual cert distribution needed!

const httpsAgent = new https.Agent({
  cert: ourSvid.cert,
  key: ourSvid.key,
  ca: federatedBundle.authorities,  // Trust cluster B's CA
  checkServerIdentity: (host, cert) => {
    verifySpiffeId(cert, 'spiffe://prod.cluster-b.io/ns/app/sa/service-b');
  }
});
```

---

## Step 6: Trust Bundle Rotation in Federation

SPIRE automatically refreshes federated trust bundles:

```
Every 5 minutes (configurable via refreshHint):
1. SPIRE Server A calls Cluster B's bundle endpoint
   GET https://spire-b.cluster-b.io/bundle
2. Cluster B returns its current trust bundle (signed by B's SPIRE Server)
3. Cluster A verifies the bundle authenticity
4. Updates the cached bundle for prod.cluster-b.io
5. All agents in Cluster A receive the updated bundle
6. Workloads in Cluster A can now verify cluster-b.io SVIDs with the new CA
```

This means CA rotation in Cluster B is transparently handled in Cluster A!

---

## Production Considerations

1. **Network connectivity:** Bundle endpoints must be reachable between clusters. Use:
   - Azure VNet peering + internal load balancers
   - Azure Private Endpoints
   - Or Azure Service Bus as a relay (for air-gapped scenarios)

2. **Bundle endpoint authentication:** Use `https_spiffe` profile (authenticates the bundle endpoint with a SPIFFE SVID) instead of `https_web` (uses CA cert pinning)

3. **Selective federation:** Not all workloads need access to federated SVIDs. Use registration entry `federatesWith` to control which workloads get federated trust bundles:
   ```
   entry create -federatesWith "spiffe://prod.cluster-b.io" ...
   ```

4. **Audit:** Log all cross-cluster connections. The SPIFFE ID in each connection clearly shows the source trust domain.

---

## ▶️ Next: [Module 04 — Envoy mTLS](../04-envoy-mtls/README.md)
