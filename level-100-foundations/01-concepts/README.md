# Level 100 — Module 01: SPIFFE & SPIRE Concepts

## 🎯 Learning Objectives

By the end of this module you will be able to:
- Explain the problem SPIFFE/SPIRE solves in one sentence
- Draw the SPIRE architecture from memory
- Describe the difference between node attestation and workload attestation
- Explain what an SVID is and its two forms
- Define trust domain, trust bundle, and federation

---

## 1. The Identity Crisis in Modern Infrastructure

### 1.1 The Problem

Picture a payment processing microservice that needs to talk to a database service. How does the database service know the request is genuinely from the payment service, and not from a rogue container, a compromised pod, or an attacker who got into the network?

Traditional approaches are fragile:

**Approach 1: Shared Secrets (Username + Password)**
```
payment-service → DB_PASSWORD=s3cr3t → database
                     ↑
       ❌ Stored in env var, often leaked in logs
       ❌ Shared across many services — blast radius is huge
       ❌ Never rotated because it's painful
       ❌ No proof of WHO is using it
```

**Approach 2: Network Segmentation (Trust the IP)**
```
payment-service (10.0.1.5) → "allow all traffic from 10.0.1.x"
                                ↑
       ❌ Any compromised container on that subnet gets access
       ❌ IPs are dynamic in Kubernetes — pods restart with new IPs
       ❌ Container escape means the attacker gets network access
       ❌ No proof of process identity — any process on the IP wins
```

**Approach 3: Long-lived TLS Certs**
```
payment-service → cert.pem (expires in 1 year) → database
                              ↑
       ❌ Cert compromise is valid for up to 1 year
       ❌ Rotation is a manual, error-prone process
       ❌ No automation — teams skip it and certs expire in prod
```

### 1.2 The SPIFFE Solution

SPIFFE addresses this with a simple principle:
> **Every workload should have a cryptographic identity that is automatically issued, rotated, and verifiable — without any human involvement.**

```
payment-service                              database
     │                                           │
     │  "I am spiffe://prod.co/payment-svc"      │
     │  (signed by our CA, auto-rotated hourly)  │
     │──────────────────────────────────────────►│
     │                                           │
     │  "I am spiffe://prod.co/database"         │
     │  (signed by our CA, auto-rotated hourly)  │
     │◄──────────────────────────────────────────│
     │                                           │
     │  ✅ Both verify each other's certs        │
     │  ✅ Connection established (mTLS)          │
     │  ✅ No shared secrets anywhere            │
```

---

## 2. SPIFFE — The Standard

SPIFFE is just a **specification** — it defines:

### 2.1 The SPIFFE ID Format

```
spiffe://<trust-domain>/<workload-path>
```

Examples:
```
spiffe://prod.example.com/ns/payments/sa/checkout-svc
spiffe://staging.example.com/workload/inventory
spiffe://iot.acmecorp.com/device/sensor-42
spiffe://corp.internal/vm/east-us/webserver
```

Rules:
- Always `spiffe://` scheme
- Trust domain is the authority (your organization's security boundary)
- Path is arbitrary — you define what makes sense for your workloads
- No IP addresses, no port numbers, no hostnames — identity is about *what* you are, not *where* you are

### 2.2 The SVID — SPIFFE Verifiable Identity Document

An SVID is the cryptographic proof. Two types:

**X.509-SVID:**
```
Standard X.509 TLS Certificate
├── Subject: O=SPIFFE, CN=<whatever>
├── Subject Alternative Name (SAN):
│   └── URI: spiffe://prod.example.com/ns/payments/sa/checkout  ← The SPIFFE ID
├── Validity: NotBefore=now, NotAfter=now+1h  ← Short-lived!
├── Key Usage: Digital Signature, Key Encipherment
└── Signed by: SPIRE Server CA
```

Used for: **Mutual TLS** between services

**JWT-SVID:**
```json
{
  "sub": "spiffe://prod.example.com/ns/payments/sa/checkout",
  "aud": ["spiffe://prod.example.com/ns/inventory/sa/stock-svc"],
  "iat": 1700000000,
  "exp": 1700003600,
  "iss": "spiffe://prod.example.com"
}
```

Used for: **Authorization headers** in HTTP APIs, short-lived bearer tokens

### 2.3 Trust Domain

A trust domain is the security boundary for a set of SPIFFE IDs. All identities in a trust domain:
- Are issued by the same root CA
- Can be verified using the same trust bundle
- Are considered "same family"

Think of it like a DNS domain but for identity. One AKS cluster = one trust domain (typically).

---

## 3. SPIRE — The Implementation

SPIRE (SPIFFE Runtime Environment) is the most widely used implementation of the SPIFFE specification. It has two components:

### 3.1 SPIRE Server

```
┌─────────────────────────────────────────────┐
│                SPIRE Server                  │
│                                             │
│  ┌─────────────┐  ┌──────────────────────┐  │
│  │  CA / PKI   │  │  Registration Store  │  │
│  │             │  │                      │  │
│  │ Signs SVIDs │  │ Workload entries:    │  │
│  │ Manages keys│  │ • SPIFFE ID          │  │
│  │             │  │ • Selectors          │  │
│  └─────────────┘  │ • TTL                │  │
│                   └──────────────────────┘  │
│  ┌──────────────────────────────────────┐   │
│  │         Node Attestation            │   │
│  │  Verifies agent identity before     │   │
│  │  issuing agent SVIDs                │   │
│  └──────────────────────────────────────┘   │
└─────────────────────────────────────────────┘
            │
            │ Signed agent SVIDs (mTLS)
            ▼
       SPIRE Agent(s)
```

The SPIRE Server:
- Is the **Certificate Authority** for the trust domain
- Maintains the **registration database** (who gets which identity)
- Authenticates SPIRE Agents via **node attestation**
- Signs SVIDs on behalf of agents

In Kubernetes: deployed as a **StatefulSet** (needs stable storage for its database and signing keys).

### 3.2 SPIRE Agent

```
┌─────────────────────────────────────────────┐
│               SPIRE Agent                   │
│           (runs on every node)              │
│                                             │
│  ┌─────────────────────────────────────┐   │
│  │        Node Attestation             │   │
│  │                                     │   │
│  │  "I am node 'aks-node-1' in         │   │
│  │   cluster 'prod-cluster'            │   │
│  │   (proven by k8s service acct token)"│  │
│  └─────────────────────────────────────┘   │
│                                             │
│  ┌─────────────────────────────────────┐   │
│  │       Workload Attestation          │   │
│  │                                     │   │
│  │  "Process X is in namespace Y       │   │
│  │   with service account Z"           │   │
│  │  → matches registration entry       │   │
│  │  → issue SVID                       │   │
│  └─────────────────────────────────────┘   │
│                                             │
│  ┌─────────────────────────────────────┐   │
│  │         Workload API                │   │
│  │                                     │   │
│  │  Unix socket: /run/spire/sockets/   │   │
│  │              agent.sock             │   │
│  │                                     │   │
│  │  gRPC API for workloads to fetch    │   │
│  │  SVIDs, trust bundles, JWTs         │   │
│  └─────────────────────────────────────┘   │
└─────────────────────────────────────────────┘
```

In Kubernetes: deployed as a **DaemonSet** (one per node).

### 3.3 How It All Fits Together — Full Flow

```
Step 1: Agent Node Attestation
══════════════════════════════
Agent starts on node → SPIRE Server
  "Here is my K8s projected service account token"
  Server verifies token with K8s API
  Server issues agent SVID
  ✅ Agent is now authenticated

Step 2: Workload Requests Identity
═══════════════════════════════════
Your app process connects to Agent's Unix socket
  Agent inspects the process: namespace=payments, sa=checkout
  Agent matches against registration entries in Server
  Server issues X.509-SVID for spiffe://prod/ns/payments/sa/checkout
  Agent returns SVID + private key + trust bundle to app
  ✅ App has its cryptographic identity

Step 3: mTLS Between Services
═══════════════════════════════
App A (checkout) connects to App B (inventory)
  Both present their X.509-SVIDs
  Both verify each other's SVIDs using the trust bundle
  ✅ Mutual authenticated, encrypted connection

Step 4: Automatic Rotation
═══════════════════════════
SVID expires in 1 hour
  SPIRE Agent fetches a new SVID from Server 30 minutes before expiry
  App is notified via the Workload API (or gets new certs transparently)
  ✅ Zero-downtime rotation, no human involvement
```

---

## 4. Node Attestation Deep Dive

**Node attestation** answers: *"Which infrastructure node is this SPIRE Agent running on?"*

This is critical because SPIRE Server needs to trust the agent before issuing any SVIDs. Different environments use different attestation plugins:

### For Kubernetes (k8s_psat — Projected Service Account Token)
This is what we use on AKS. The agent uses a **Kubernetes projected service account token** with a specific audience:

```
Agent → K8s API: "Here is my projected token for audience 'spire-server'"
K8s API → Agent: validates token
Agent → SPIRE Server: "Here is my validated K8s token"
SPIRE Server → K8s API: "Is this a valid token from cluster X?"
K8s API → SPIRE Server: "Yes, it's from node aks-nodepool1-12345"
SPIRE Server: ✅ Issues agent SVID for that node
```

### Why Not Just Use the Default K8s Service Account Token?
The default SA token can be replayed — it doesn't have an expiry or audience restriction. Projected tokens:
- Have a specific audience (no replay to other services)
- Have a short expiry
- Are rotated by kubelet automatically

---

## 5. Workload Attestation Deep Dive

**Workload attestation** answers: *"Which workload (process) is connecting to the Workload API?"*

When your app calls the Workload API via the Unix socket, the agent:
1. Gets the caller's PID (from the socket credentials)
2. Queries the kernel / container runtime for process metadata
3. Looks up matching registration entries
4. Issues the appropriate SVID

In Kubernetes, the agent uses the `k8s` workload attestor which queries the local kubelet API to get pod metadata for a given container PID.

---

## 6. Registration Entries

Registration entries are the policy definitions in SPIRE. They say:
> "If a workload with these selectors requests an SVID, give it this SPIFFE ID."

Example entry:
```
SPIFFE ID:  spiffe://prod.example.com/ns/payments/sa/checkout
Parent ID:  spiffe://prod.example.com/spire/agent/k8s_psat/prod-cluster/node-abc
Selectors:
  k8s:ns:payments          ← pod must be in 'payments' namespace
  k8s:sa:checkout-service  ← pod must use 'checkout-service' service account
TTL:        3600           ← SVID valid for 1 hour
DNS Names:  checkout.payments.svc.cluster.local
```

### Selector Types for Kubernetes

| Selector | Example | Meaning |
|----------|---------|---------|
| `k8s:ns` | `k8s:ns:payments` | Pod in namespace |
| `k8s:sa` | `k8s:sa:my-service` | Pod uses service account |
| `k8s:pod-label` | `k8s:pod-label:app:web` | Pod has label |
| `k8s:container-name` | `k8s:container-name:app` | Specific container in pod |
| `k8s:pod-name` | `k8s:pod-name:web-7d9f` | Specific pod name |

---

## 7. What SPIFFE Is NOT

Common misconceptions:
- ❌ SPIFFE is not an authorization system (it proves *who* you are, not *what* you can do)
- ❌ SPIRE is not a service mesh (it's identity infrastructure — use Istio/Linkerd on top)
- ❌ SPIFFE IDs are not capabilities — you still need authorization logic
- ❌ SPIRE is not a secret manager — use Vault/Azure Key Vault for secrets

---

## ✅ Knowledge Check

Before moving to Module 02, make sure you can answer:

1. What is a SPIFFE ID and what does its format look like?
2. What is the difference between X.509-SVID and JWT-SVID? When do you use each?
3. What are the two components of SPIRE and what does each one do?
4. What is the difference between node attestation and workload attestation?
5. What happens when an SVID expires?
6. Why are short-lived SVIDs better than long-lived certificates?

---

## 📚 Additional Reading

- [SPIFFE Specification (GitHub)](https://github.com/spiffe/spiffe/blob/main/standards/SPIFFE.md)
- [SPIFFE X.509-SVID Standard](https://github.com/spiffe/spiffe/blob/main/standards/X509-SVID.md)
- [SPIFFE JWT-SVID Standard](https://github.com/spiffe/spiffe/blob/main/standards/JWT-SVID.md)
- [SPIRE Architecture](https://spiffe.io/docs/latest/spire-about/spire-concepts/)

---

## ▶️ Next: [Module 02 — Local Setup with kind](../02-local-setup/README.md)
