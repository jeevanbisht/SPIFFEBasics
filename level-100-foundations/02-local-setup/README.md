# Level 100 — Module 02: Local Setup with `kind`

## 🎯 Learning Objectives

- Install all prerequisites
- Create a local Kubernetes cluster with `kind`
- Deploy SPIRE Server and SPIRE Agent
- Register a test workload and verify its SVID is issued
- Understand SPIRE's health and status commands

---

## Prerequisites

Run the prerequisites checker first:

```bash
./prereqs-check.sh
```

You need:
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) (running)
- [`kind`](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) v0.20+
- [`kubectl`](https://kubernetes.io/docs/tasks/tools/) v1.28+
- `openssl` (usually pre-installed on macOS/Linux; use Git Bash on Windows)
- `curl`

---

## What We're Building

```
kind cluster: "spiffe-lab"
├── control-plane node
│
├── spire namespace
│   ├── spire-server (StatefulSet, 1 replica)
│   │   ├── SPIRE Server process
│   │   └── SQLite DB (PersistentVolumeClaim)
│   │
│   └── spire-agent (DaemonSet, 1 per node)
│       ├── SPIRE Agent process
│       └── Unix socket: /run/spire/sockets/agent.sock
│
└── default namespace
    └── test-workload (Pod)
        └── Shares /run/spire/sockets from host (via hostPath)
```

---

## Step 1: Create the kind Cluster

```bash
# From this directory
kind create cluster --name spiffe-lab --config kind-config.yaml

# Verify it's running
kubectl cluster-info --context kind-spiffe-lab

# Set context for the rest of this module
kubectl config use-context kind-spiffe-lab
```

The `kind-config.yaml` in this directory creates a single-node cluster with the settings SPIRE needs.

---

## Step 2: Deploy SPIRE

We use the official SPIRE Kubernetes manifests, slightly customized for this tutorial:

```bash
# Create the spire namespace
kubectl apply -f spire/k8s/namespace.yaml

# Deploy SPIRE Server
kubectl apply -f spire/k8s/server-service-account.yaml
kubectl apply -f spire/k8s/server-cluster-role.yaml
kubectl apply -f spire/k8s/server-configmap.yaml
kubectl apply -f spire/k8s/server-statefulset.yaml
kubectl apply -f spire/k8s/server-service.yaml

# Wait for server to be ready
kubectl -n spire rollout status statefulset/spire-server --timeout=60s

# Deploy SPIRE Agent
kubectl apply -f spire/k8s/agent-service-account.yaml
kubectl apply -f spire/k8s/agent-cluster-role.yaml
kubectl apply -f spire/k8s/agent-configmap.yaml
kubectl apply -f spire/k8s/agent-daemonset.yaml

# Wait for agent to be ready
kubectl -n spire rollout status daemonset/spire-agent --timeout=60s
```

Or use the helper script:

```bash
./install-spire-local.sh
```

---

## Step 3: Verify SPIRE is Running

```bash
# Check pods
kubectl -n spire get pods
# Expected output:
# NAME             READY   STATUS    RESTARTS   AGE
# spire-agent-xxx  1/1     Running   0          30s
# spire-server-0   1/1     Running   0          60s

# Check SPIRE Server health
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server healthcheck
# Expected: Server is healthy.

# Check SPIRE Agent health
kubectl -n spire exec -it $(kubectl -n spire get pod -l app=spire-agent -o jsonpath='{.items[0].metadata.name}') -- \
  /opt/spire/bin/spire-agent healthcheck
# Expected: Agent is healthy.
```

---

## Step 4: Explore SPIRE Server State

```bash
SPIRE_SERVER_POD=$(kubectl -n spire get pods -l app=spire-server -o name | head -1)

# View the trust bundle (the CA cert for our trust domain)
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server bundle show

# List registration entries (should be empty initially)
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show

# List attested nodes (should show the agent after it starts)
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server agent list
```

---

## Step 5: Register a Test Workload

Now we'll create a registration entry that says:
> "Any pod in the `default` namespace with service account `default` should get the SPIFFE ID `spiffe://example.org/ns/default/sa/default`"

```bash
# Get the agent SPIFFE ID (used as parent ID for workload entries)
AGENT_SPIFFEID=$(kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server agent list -format json | \
  python3 -c "import json,sys; agents=json.load(sys.stdin); print(agents[0]['id']['path'])" 2>/dev/null | tr -d '\r')

echo "Agent SPIFFE ID path: $AGENT_SPIFFEID"

# Create a registration entry for our test workload
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -parentID "spiffe://example.org/spire/agent/k8s_psat/spiffe-lab/${AGENT_SPIFFEID##*/}" \
    -spiffeID "spiffe://example.org/ns/default/sa/default" \
    -selector "k8s:ns:default" \
    -selector "k8s:sa:default" \
    -ttl 3600

# Verify the entry was created
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show
```

---

## Step 6: Deploy a Test Workload and Fetch an SVID

```bash
# Deploy the test workload pod
kubectl apply -f spire/k8s/test-workload.yaml

# Wait for it to start
kubectl wait --for=condition=Ready pod/test-workload --timeout=30s

# Use spire-agent inside the workload to fetch an SVID
kubectl exec -it test-workload -- \
  /opt/spire/bin/spire-agent api fetch x509 \
    -socketPath /run/spire/sockets/agent.sock

# You should see something like:
# Received 1 svid after 0 s
# SPIFFE ID: spiffe://example.org/ns/default/sa/default
# SVID Valid After:  2024-01-15 10:00:00 +0000 UTC
# SVID Valid Until:  2024-01-15 11:00:00 +0000 UTC  ← 1 hour TTL!
# CA #1 Valid After: ...
# CA #1 Valid Until: ...
```

---

## Step 7: Inspect the Certificate

```bash
# Fetch the X.509 SVID and save to files
kubectl exec -it test-workload -- \
  /opt/spire/bin/spire-agent api fetch x509 \
    -socketPath /run/spire/sockets/agent.sock \
    -write /tmp/svid

# The SVID cert is now at /tmp/svid.0.pem (inside the pod)
# Let's inspect it:
kubectl exec -it test-workload -- \
  openssl x509 -in /tmp/svid.0.pem -text -noout | grep -A5 "Subject Alternative Name"

# You should see:
# X509v3 Subject Alternative Name:
#     URI:spiffe://example.org/ns/default/sa/default
#                   ↑
#         The SPIFFE ID is in the SAN URI field!

# Check the validity window
kubectl exec -it test-workload -- \
  openssl x509 -in /tmp/svid.0.pem -text -noout | grep -E "Not Before|Not After"

# You'll see a ~1 hour validity window
```

---

## Step 8: Fetch a JWT-SVID

```bash
# Fetch a JWT-SVID for a specific audience
kubectl exec -it test-workload -- \
  /opt/spire/bin/spire-agent api fetch jwt \
    -socketPath /run/spire/sockets/agent.sock \
    -audience "test-audience"

# You'll get a JWT token. Let's decode it:
JWT=$(kubectl exec -it test-workload -- \
  /opt/spire/bin/spire-agent api fetch jwt \
    -socketPath /run/spire/sockets/agent.sock \
    -audience "test-audience" 2>/dev/null | grep "^spiffe:" | awk '{print $2}' | tr -d '\r')

echo "JWT: $JWT"

# Decode the payload (base64 decode the middle part)
echo $JWT | cut -d'.' -f2 | base64 -d 2>/dev/null | python3 -m json.tool
# Should show:
# {
#   "sub": "spiffe://example.org/ns/default/sa/default",
#   "aud": ["test-audience"],
#   "exp": ...,
#   "iat": ...,
#   "iss": "https://..."
# }
```

---

## Understanding What Just Happened

```
Timeline of Events:
─────────────────────────────────────────────────────────────────
1. kind cluster starts
2. SPIRE Server starts → generates CA key → creates trust bundle
3. SPIRE Agent starts → sends k8s_psat token to Server
4. Server validates token with K8s API → issues Agent SVID
5. Agent is now authenticated to Server (node attestation complete)
6. You created a registration entry (ns=default, sa=default → SPIFFE ID)
7. Test workload pod starts → process connects to Agent's Unix socket
8. Agent looks up process metadata: namespace=default, sa=default
9. Agent finds matching registration entry
10. Agent requests SVID from Server
11. Server signs SVID with CA key
12. Agent returns SVID + private key + trust bundle to workload
13. ✅ Workload has its cryptographic identity!
```

---

## Cleanup

```bash
kind delete cluster --name spiffe-lab
```

---

## 🔍 Troubleshooting

**Agent pods in `Pending` state:**
```bash
kubectl -n spire describe pod -l app=spire-agent
# Check for resource constraints or image pull issues
```

**Agent `CrashLoopBackOff`:**
```bash
kubectl -n spire logs -l app=spire-agent --previous
# Usually a configuration error — check agent-configmap.yaml
```

**No SVID returned for workload:**
```bash
# Check if registration entry exists and selectors match
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show

# Check agent logs for attestation attempts
kubectl -n spire logs -l app=spire-agent | grep -i "workload\|attestation\|error"
```

**Agent can't connect to Server:**
```bash
# Check server service is available
kubectl -n spire get svc spire-server
# Agent connects to spire-server.spire.svc.cluster.local:8081
```

---

## ▶️ Next: [Module 03 — SVID Exploration Lab](../03-svid-lab/README.md)
