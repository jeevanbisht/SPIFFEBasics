# Level 200 — Module 03: mTLS Demo Application

## 🎯 Objectives

- Deploy a realistic two-service demo app (frontend + backend)
- Each service gets a unique SPIFFE ID automatically
- Services communicate exclusively via mTLS using their SVIDs
- No passwords, no API keys, no secrets anywhere

---

## The Demo Application

We build a simple **order management system**:

```
User Browser
    │
    │ HTTP (plain)
    ▼
┌─────────────┐        mTLS (SPIFFE SVIDs)        ┌─────────────┐
│  frontend   │◄──────────────────────────────────►│   backend   │
│             │                                    │             │
│ Node.js     │  spiffe://prod.spiffe-tutorial.io  │  Node.js    │
│ Express     │  /ns/demo/sa/frontend              │  Express    │
└─────────────┘                                    └─────────────┘
     │                                                   │
     │ Fetch SVID from SPIRE Agent                       │ Fetch SVID from SPIRE Agent
     ▼                                                   ▼
  /run/spire/sockets/agent.sock             /run/spire/sockets/agent.sock
```

### Security Properties

- Frontend presents its X.509-SVID to backend (client auth)
- Backend verifies the frontend's SVID against the trust bundle
- Backend presents its X.509-SVID to frontend (server auth)
- Frontend verifies the backend's SVID against the trust bundle
- **No certificate pre-distribution** — both get certs from SPIRE
- **Automatic rotation** — SPIRE refreshes certs every 30 min (50% of 1h TTL)

---

## Architecture

```
demo namespace
├── ServiceAccount: frontend
├── ServiceAccount: backend
│
├── Deployment: frontend (2 replicas)
│   ├── Container: app (Node.js)
│   │   └── Uses SPIFFE Workload API via @spiffe/spiffe-workload-api npm pkg
│   └── Mount: /run/spire/sockets (from node hostPath)
│
└── Deployment: backend (2 replicas)
    ├── Container: app (Node.js)
    │   └── Uses SPIFFE Workload API via @spiffe/spiffe-workload-api npm pkg
    └── Mount: /run/spire/sockets (from node hostPath)
```

---

## Step 1: Create Namespace and Service Accounts

```bash
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/service-accounts.yaml
```

---

## Step 2: Create Registration Entries

We register both services so they get SPIFFE IDs:

```bash
# Wait for SPIRE to be ready
kubectl -n spire-system wait --for=condition=Ready pod -l app=spire-server --timeout=120s

# Create registration entries for frontend and backend
kubectl apply -f k8s/spiffe-registration-entries.yaml
```

Or manually via SPIRE CLI:
```bash
# Frontend identity
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -spiffeID "spiffe://prod.spiffe-tutorial.io/ns/demo/sa/frontend" \
    -parentID "spiffe://prod.spiffe-tutorial.io/spire/agent/k8s_psat/aks-spiffe-prod/$(kubectl -n spire-system exec -it spire-server-0 -- /opt/spire/bin/spire-server agent list -format json | python3 -c 'import json,sys; a=json.load(sys.stdin); print(a[0]["id"]["path"].split("/")[-1])' 2>/dev/null | tr -d '\r')" \
    -selector "k8s:ns:demo" \
    -selector "k8s:sa:frontend" \
    -ttl 3600

# Backend identity
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -spiffeID "spiffe://prod.spiffe-tutorial.io/ns/demo/sa/backend" \
    -parentID "..." \
    -selector "k8s:ns:demo" \
    -selector "k8s:sa:backend" \
    -ttl 3600
```

---

## Step 3: Build and Push App Images

```bash
source ../../../../scripts/.env  # Load UNIQUE_SUFFIX
ACR_LOGIN_SERVER="acrspiffe${UNIQUE_SUFFIX}.azurecr.io"

# Login to ACR
az acr login --name "acrspiffe${UNIQUE_SUFFIX}"

# Build frontend
docker build -t "${ACR_LOGIN_SERVER}/demo-frontend:latest" ./apps/frontend/
docker push "${ACR_LOGIN_SERVER}/demo-frontend:latest"

# Build backend
docker build -t "${ACR_LOGIN_SERVER}/demo-backend:latest" ./apps/backend/
docker push "${ACR_LOGIN_SERVER}/demo-backend:latest"
```

---

## Step 4: Deploy the Demo App

```bash
# Update image references in manifests
export ACR_LOGIN_SERVER="acrspiffe${UNIQUE_SUFFIX}.azurecr.io"

# Deploy
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/service-accounts.yaml
kubectl apply -f k8s/backend-deployment.yaml
kubectl apply -f k8s/backend-service.yaml
kubectl apply -f k8s/frontend-deployment.yaml
kubectl apply -f k8s/frontend-service.yaml

# Wait for rollout
kubectl -n demo rollout status deployment/frontend
kubectl -n demo rollout status deployment/backend
```

---

## Step 5: Observe mTLS in Action

```bash
# Exec into frontend pod
FRONTEND_POD=$(kubectl -n demo get pod -l app=frontend -o name | head -1)
kubectl -n demo exec -it "${FRONTEND_POD}" -- bash

# Inside the pod — make a request to backend
curl -s http://backend.demo.svc.cluster.local:8080/orders
# ← This goes over mTLS! (transparent to curl because the app handles it)

# Check the app's certificate
curl -v https://backend.demo.svc.cluster.local:8443/ 2>&1 | grep -E "subject|issuer|expire"
```

```bash
# Watch certificate rotation in real time
kubectl -n demo logs -f deployment/frontend | grep -E "SVID|rotat|cert"
```

```bash
# Try to connect to backend WITHOUT a valid SVID (from outside the mesh)
kubectl run attacker --image=curlimages/curl --rm -it --restart=Never -- \
  curl --insecure https://backend.demo.svc.cluster.local:8443/orders
# ← Connection refused or TLS handshake failure (no valid SVID)
```

---

## Step 6: What the Code Does

The frontend application (see `apps/frontend/src/index.js`) uses the SPIFFE Workload API:

```javascript
// Simplified version of what the app does:
const { X509Source } = require('@spiffe/spiffe-workload-api');

const source = await X509Source.create({
  socketPath: '/run/spire/sockets/agent.sock'
});

// source.svids contains our X.509 SVID (refreshed automatically)
// source.x509BundleSet contains trust bundles for TLS verification

// Create an HTTPS agent using SPIFFE SVIDs for mTLS
const httpsAgent = new https.Agent({
  cert: source.svids[0].certificates,      // Our cert
  key: source.svids[0].privateKey,          // Our private key
  ca: source.x509BundleSet.getBundleForTrustDomain('prod.spiffe-tutorial.io'),
  // Verify peer cert against trust bundle (not against system CA)
  checkServerIdentity: (host, cert) => verifySPIFFEID(cert, expectedSPIFFEID)
});

// Now make mTLS requests
const response = await fetch('https://backend:8443/orders', { agent: httpsAgent });
```

---

## ✅ What We Proved

By the end of this module:
1. **No secrets were needed** — not a single password, API key, or pre-shared cert
2. **Both services have cryptographic identities** — provable, verifiable
3. **Unauthorized callers are rejected** — no SVID = no connection
4. **Rotation is automatic** — certs refresh without restarts

---

## ▶️ Next: [Module 04 — Workload Registration Patterns](../04-workload-registration/README.md)
