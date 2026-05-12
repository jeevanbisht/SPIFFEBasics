# SPIFFE & SPIRE on Azure — Deep Dive Architecture

## Certificate Chain of Trust

This document explains how the certificate trust chain works in this tutorial at each level.

---

## Level 100 — Self-Signed CA (Local Dev)

```
SPIRE Server (self-signed root CA)
│
│  CA cert: stored in SQLite + keys.json on disk
│  Subject: O=SPIFFE Tutorial
│
└── SVID issued to workload
    Subject: (empty)
    SAN URI: spiffe://example.org/ns/default/sa/default
    Signed by: SPIRE Server CA
    TTL: 1 hour

Trust Bundle:
  Contains: SPIRE Server CA cert
  Distributed to: all agents, all workloads

Verification:
  Workload A verifies Workload B's SVID:
    openssl verify -CAfile <trust_bundle> <workload_b_svid>
```

---

## Level 200 — AKS Self-Signed CA

```
Same as Level 100 but:
- Running on AKS (not kind)
- Using Azure Disk for persistence
- Node attestation via k8s_psat (projected SA tokens)
- Workload attestation via kubelet API (not local unix)
- Storage Class: managed-csi (Azure Disk)
```

---

## Level 300 — Azure Key Vault Root CA

```
Azure Key Vault (HSM-backed)
│
│  Key: spire-root-ca (EC-P256 or RSA-4096)
│  Never exported — signing happens inside Key Vault
│
└── SPIRE Server (intermediate CA)
    │  Intermediate cert signed by Key Vault
    │  SPIRE generates intermediate key (in-memory)
    │  Rotates every 24 hours
    │
    └── SVID issued to workload
        Chain:
          workload.cert → intermediate.cert → root.cert (Key Vault)
        Trust Bundle:
          Contains: intermediate CA cert + root CA cert
          Both required for full chain verification
```

---

## SVID Lifecycle — Detailed Flow

```
T+0s:  Pod starts
T+1s:  Process connects to /run/spire/sockets/agent.sock
T+2s:  SPIRE Agent reads caller's PID (socket credential)
T+3s:  Agent queries kubelet: GET /pods → finds container by PID
T+4s:  Agent extracts: namespace=demo, sa=frontend, labels={app:frontend}
T+5s:  Agent queries SPIRE Server: "Any entries for ns=demo, sa=frontend?"
T+6s:  Server finds matching entry → issues SVID
T+7s:  SVID returned to agent: cert + private key + trust bundle
T+8s:  Agent returns to workload via Workload API
T+9s:  Workload has its identity! (cert valid for 1 hour)
       Private key NEVER leaves the workload — only the cert is signed by SPIRE

T+30m: SPIRE Agent proactively renews (at 50% of TTL)
T+30m: New SVID issued — same SPIFFE ID, new cert, new keypair
T+30m: Agent notifies workload via Workload API stream
T+30m: Workload (or app using X509Source) picks up new cert

T+60m: Old cert expires (but workload already has the new one)
       If renewal failed: workload gets error on Workload API call
       Recommendation: app should handle SVID unavailability gracefully
```

---

## k8s_psat Node Attestation — Deep Dive

The `k8s_psat` (Kubernetes Projected Service Account Token) attestor is the recommended way to attest SPIRE Agents in Kubernetes:

```
1. Kubernetes kubelet creates a projected service account token for the agent pod:
   {
     "iss": "https://kubernetes.default.svc.cluster.local",
     "sub": "system:serviceaccount:spire-system:spire-agent",
     "aud": ["spire-server"],  ← audience restriction!
     "exp": T+7200,            ← 2-hour expiry
     "kubernetes.io": {
       "namespace": "spire-system",
       "pod": {
         "name": "spire-agent-xxxxx",
         "uid": "abc-123"
       },
       "node": {
         "name": "aks-nodepool1-12345-vmss000000"  ← THE NODE NAME!
       }
     }
   }

2. SPIRE Agent sends this token to SPIRE Server

3. SPIRE Server calls Kubernetes TokenReview API:
   POST /apis/authentication.k8s.io/v1/tokenreviews
   { "spec": { "token": "<token>", "audiences": ["spire-server"] } }

4. Kubernetes validates:
   - Token is signed by cluster (valid JWT)
   - Audience matches (anti-replay)
   - Token not expired
   - Returns: { "status": { "authenticated": true, "user": {...}, "extra": {...} } }

5. SPIRE Server extracts the node UID or node name from the response

6. SPIRE issues agent SVID:
   spiffe://prod.spiffe-tutorial.io/spire/agent/k8s_psat/<cluster-name>/<node-uid>

7. From now on, workload entries for this agent use this SVID as parent:
   Registration Entry:
     parentID: spiffe://prod.spiffe-tutorial.io/spire/agent/k8s_psat/aks-spiffe-prod/abc-123
     spiffeID: spiffe://prod.spiffe-tutorial.io/ns/demo/sa/frontend
     selectors: k8s:ns:demo, k8s:sa:frontend
```

---

## Workload Attestation — Kubernetes Attestor

```
1. Workload process connects to /run/spire/sockets/agent.sock (Unix socket)

2. Kernel provides socket peer credentials to agent:
   { pid: 12345, uid: 1000, gid: 1000 }

3. SPIRE Agent reads /proc/12345/cgroup to determine container ID

4. Agent calls local kubelet API:
   GET https://localhost:10250/pods
   (Note: agent runs with hostPID=true to access /proc)

5. Kubelet returns pod list; agent finds pod containing container with cgroup ID

6. Agent extracts from pod spec:
   - namespace: demo
   - serviceAccountName: frontend
   - labels: { app: frontend, version: stable }
   - podName: frontend-7d9f-xxxxx
   - containerName: app

7. Agent queries SPIRE Server for matching registration entries:
   "Find entries with parent=<agent SVID> and selectors matching k8s:ns:demo + k8s:sa:frontend"

8. Server returns matching entries with SPIFFE IDs to issue

9. Agent fetches SVIDs from Server for those entries

10. Agent returns SVIDs to workload
```

---

## Trust Bundle Distribution

```
SPIRE Server
│  Holds the definitive trust bundle for the trust domain
│  Also holds federated bundles (Level 300)
│
│  API: /spiffe/v1/bundle (internal)
│
└── SPIRE Agent (syncs every 5 minutes or on update)
    │  Caches the trust bundle locally
    │
    └── Workload (receives on every Workload API call)
        The FetchX509SVID and FetchX509Bundles responses include:
        - X509BundleSet: map[trustDomain → []caCerts
        - Also includes federated trust domains (if configured)
        
        Workloads use this to verify PEER certificates
        (Not their own cert — they get that from SPIRE)
```
