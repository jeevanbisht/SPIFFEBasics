# SPIFFE & SPIRE Glossary

A complete reference for all terminology used in this tutorial series.

---

## Core SPIFFE Concepts

### SPIFFE — Secure Production Identity Framework For Everyone
An open standard (CNCF project) that defines a universal framework for workload identity. SPIFFE is the *specification*; SPIRE is the most common *implementation*. Think of SPIFFE like OAuth — it defines the rules, and SPIRE is one implementation of those rules.

### SPIFFE ID
A URI that uniquely identifies a workload within a trust domain.

**Format:** `spiffe://<trust-domain>/<path>`

**Examples:**
```
spiffe://prod.example.com/ns/payments/sa/checkout
spiffe://staging.example.com/workload/order-service
spiffe://corp.internal/vm/us-east-1/web-server-01
```

Rules:
- Scheme is always `spiffe://`
- Trust domain is the authority (like a DNS domain)
- Path identifies the specific workload
- No query strings or fragments allowed

### SVID — SPIFFE Verifiable Identity Document
The cryptographic proof of a workload's identity. An SVID is either:

1. **X.509-SVID:** A TLS certificate where the SPIFFE ID appears in the Subject Alternative Name (SAN) URI field. Used for mTLS.
2. **JWT-SVID:** A JSON Web Token where the SPIFFE ID is the `sub` claim. Used for service-to-service API authorization.

### Trust Domain
The security boundary within which identities are trusted. All SPIFFE IDs in a system share a trust domain. A trust domain has:
- A **root CA** (managed by SPIRE Server)
- A **trust bundle** (the CA certificate(s) that workloads use to verify SVIDs)

Example: All services in your production cluster share `spiffe://prod.example.com`.

### Trust Bundle
The set of CA certificates for a trust domain. Workloads use trust bundles to verify other workloads' SVIDs. When you federate two trust domains, you exchange trust bundles.

### Workload API
A gRPC API exposed by SPIRE Agent over a Unix domain socket (`/run/spire/sockets/agent.sock`). Workloads call this API to:
- Fetch their X.509-SVID
- Fetch their JWT-SVID for a specific audience
- Watch for SVID rotation events

---

## SPIRE Components

### SPIRE Server
The central authority in a SPIRE deployment. Responsibilities:
- Acts as a Certificate Authority (CA) or delegates to an upstream CA
- Maintains the registry of workload registration entries
- Signs SVIDs and issues them to agents
- Communicates with agents over mutual TLS

Typically deployed as a **StatefulSet** in Kubernetes (needs persistent storage for its SQLite database and keys).

### SPIRE Agent
Runs on every node that has workloads needing identity. Responsibilities:
- Attests the node to SPIRE Server (proves "I am node X in cluster Y")
- Runs workload attestation for each process requesting an SVID
- Caches SVIDs locally and serves them via the Workload API
- Rotates SVIDs before expiry

Typically deployed as a **DaemonSet** in Kubernetes.

### Node Attestation
The process by which a SPIRE Agent proves to the SPIRE Server which node it's running on. Different attestation methods ("attestors") are used for different environments:

| Attestor | Where Used | How It Works |
|----------|-----------|--------------|
| `k8s_psat` | Kubernetes | Agent uses a projected service account token |
| `azure_msi` | Azure VMs | Agent uses Azure Managed Identity token |
| `aws_iid` | AWS EC2 | Agent uses EC2 instance identity document |
| `x509pop` | Any | Agent uses a pre-existing X.509 cert |
| `join_token` | Dev/testing | Agent uses a pre-shared token |

### Workload Attestation
The process by which SPIRE Agent determines *which process* is connecting to the Workload API and matches it against registration entries. The agent uses OS-level information:

| Attestor | What It Checks |
|----------|---------------|
| `k8s` | Kubernetes pod UID, namespace, service account |
| `unix` | UID, GID, PID of the connecting process |
| `docker` | Container labels, image, env vars |

### Registration Entry
A record in SPIRE Server that maps workload selectors to a SPIFFE ID. Example:

```
SPIFFE ID: spiffe://prod.example.com/ns/default/sa/frontend
Parent ID: spiffe://prod.example.com/k8s-agent/node1
Selectors:
  - k8s:ns:default
  - k8s:sa:frontend
TTL: 3600
```

This says: "If an agent attests a workload in namespace `default` with service account `frontend`, give it the SPIFFE ID shown above."

### Selector
An attribute used to match a workload during attestation. Selectors are key-value pairs:
- `k8s:ns:payments` — workload is in the "payments" namespace
- `k8s:sa:checkout` — workload uses the "checkout" service account
- `k8s:pod-label:app:web` — workload pod has label `app=web`
- `unix:uid:1000` — process runs as UID 1000

---

## Deployment Concepts

### Upstream Authority
SPIRE Server can use an external CA as its root of trust instead of self-signing. Upstream authority plugins include:
- `disk` — Use a CA key stored on disk
- `aws_pca` — AWS Private Certificate Authority
- **`azure_keyvault`** — Azure Key Vault (Level 300 of this tutorial)
- `vault` — HashiCorp Vault

### OIDC Discovery Provider (ODP)
A SPIRE feature that exposes the SPIRE CA as an OpenID Connect identity provider. This allows external systems (like Azure AD) to verify JWT-SVIDs, enabling **passwordless access to cloud resources** — a workload with a SPIFFE SVID can exchange it for an Azure access token.

### Federation
The ability for workloads in one trust domain to verify SVIDs from another trust domain. SPIRE supports federation by:
1. Configuring both SPIRE Servers with each other's trust bundle endpoint
2. Automatically syncing trust bundles
3. Allowing workloads to present SVIDs across cluster/cloud boundaries

### SVID TTL (Time-To-Live)
How long an SVID is valid before expiring. SPIRE automatically rotates SVIDs before they expire (by default, at 50% of TTL). Short TTLs (e.g., 1 hour) limit the blast radius of a compromised certificate.

---

## Related Technologies

### mTLS — Mutual TLS
TLS where *both* the client and server present certificates to authenticate each other. SPIFFE X.509-SVIDs enable mTLS between workloads without pre-distributing certificates or secrets.

### Envoy
A high-performance proxy often used as a sidecar alongside workloads. Envoy has native SPIFFE/SDS support — it can fetch X.509-SVIDs from the SPIRE Agent and use them for mTLS automatically, making your application code identity-unaware.

### SDS — Secret Discovery Service
A gRPC API (part of Envoy's xDS protocol) that allows Envoy to dynamically fetch TLS certificates. SPIRE implements SDS, so Envoy agents can automatically get and rotate SVIDs.

### Workload Identity Federation
A mechanism (supported by Azure AD, GCP, AWS) that allows external OIDC providers (like SPIRE) to issue tokens that are trusted by cloud IAM systems. In practice: a workload with a SPIFFE SVID can get an Azure access token without any secrets or managed identities.

### Azure Workload Identity
Microsoft's implementation of workload identity federation for Kubernetes. Works by:
1. An AKS cluster exposes a Kubernetes OIDC endpoint
2. Azure AD trusts that OIDC endpoint
3. Pods with a projected service account token can exchange it for an Azure access token

SPIRE can act as the OIDC provider instead of (or alongside) the AKS-native one.
