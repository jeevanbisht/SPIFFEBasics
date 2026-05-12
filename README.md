# SPIFFE & SPIRE on Azure — World-Class Hands-On Tutorial

> **From zero to production-grade workload identity on Azure Kubernetes Service**

[![SPIFFE](https://img.shields.io/badge/SPIFFE-Standard-blue)](https://spiffe.io)
[![SPIRE](https://img.shields.io/badge/SPIRE-v1.x-green)](https://github.com/spiffe/spire)
[![Azure](https://img.shields.io/badge/Azure-AKS-0078D4)](https://azure.microsoft.com/en-us/products/kubernetes-service)
[![License](https://img.shields.io/badge/License-MIT-yellow)](LICENSE)

---

## 🎯 What You'll Learn

This tutorial takes you from understanding **why workload identity matters** all the way to running a **production-grade, zero-trust identity infrastructure** on Azure.

| Level | Focus | Time Estimate |
|-------|-------|---------------|
| [**Level 100 — Foundations**](./level-100-foundations/) | SPIFFE/SPIRE concepts, local hands-on lab | 2–3 hours |
| [**Level 200 — Azure Deployment**](./level-200-azure/) | AKS cluster, SPIRE in production, mTLS demo | 4–6 hours |
| [**Level 300 — Advanced Scenarios**](./level-300-advanced/) | Key Vault CA, OIDC federation, multi-cluster | 6–8 hours |

---

## 🤔 The Problem SPIFFE/SPIRE Solves

In modern distributed systems, **services need to prove who they are** to other services. The traditional approach:

```
❌ Traditional (broken) approach
─────────────────────────────────
• Long-lived API keys stored in environment variables
• Shared database passwords in config files
• IP-based allowlists ("trust everything from 10.0.0.x")
• Certificates that never rotate
• No cryptographic proof of workload identity
```

```
✅ SPIFFE/SPIRE approach
─────────────────────────
• Every workload gets a cryptographic identity (SVID)
• Short-lived, auto-rotating certificates (default: 1 hour)
• Identity is based on workload attributes (not IP/port)
• Mutual TLS between all services — no shared secrets
• Works across clouds, VMs, containers, serverless
```

---

## 📐 Architecture Overview

```
┌─────────────────────────────────────────────────────────────┐
│                     SPIRE Architecture                       │
│                                                             │
│  ┌─────────────┐        ┌──────────────────────────────┐   │
│  │ SPIRE Server│        │         AKS Node              │   │
│  │             │◄──────►│  ┌────────────┐              │   │
│  │ • CA / PKI  │  mTLS  │  │SPIRE Agent │              │   │
│  │ • Registry  │        │  │            │◄─────┐       │   │
│  │ • Policies  │        │  │ • Attests  │      │       │   │
│  └─────────────┘        │  │ • Issues   │   Workload   │   │
│                         │  │   SVIDs    │   API (Unix  │   │
│                         │  └────────────┘   socket)   │   │
│                         │         ▲           │        │   │
│                         │         │    ┌──────▼──────┐ │   │
│                         │         │    │  Workload   │ │   │
│                         │         │    │  (your app) │ │   │
│                         │         │    │             │ │   │
│                         │         │    │ Fetches SVID│ │   │
│                         └─────────┴────┴─────────────┴─┘   │
└─────────────────────────────────────────────────────────────┘
```

### Key Concepts at a Glance

| Concept | What It Is |
|---------|-----------|
| **SPIFFE** | Standard — defines what a workload identity looks like |
| **SPIFFE ID** | URI like `spiffe://prod.example.com/ns/default/sa/frontend` |
| **SVID** | X.509 cert or JWT token that carries the SPIFFE ID |
| **SPIRE** | Implementation — issues and manages SVIDs |
| **Trust Domain** | Security boundary (like a DNS domain for identities) |
| **Node Attestation** | How an agent proves *which node* it's running on |
| **Workload Attestation** | How an agent proves *which process* is requesting an SVID |

---

## 🚀 Quick Start (5 minutes)

```bash
# Clone this repo
git clone https://github.com/your-org/spiffe-azure-tutorial.git
cd spiffe-azure-tutorial

# Check prerequisites
./scripts/check-prereqs.sh

# Start with Level 100 (local, no cloud needed)
cd level-100-foundations/02-local-setup
./install-spire-local.sh
```

---

## 📋 Prerequisites

### For Level 100 (Local)
- Docker Desktop (4.x+)
- `kind` — [install guide](https://kind.sigs.k8s.io/docs/user/quick-start/)
- `kubectl`
- `openssl` (for cert inspection)

### For Level 200+ (Azure)
- Azure CLI (`az`) — logged in with `az login`
- Azure subscription with Contributor access
- `helm` (v3.x+)
- `kubectl`
- Terraform >= 1.5 **or** Azure Bicep CLI

---

## 🗂️ Repository Structure

```
spiffe-azure-tutorial/
├── README.md                          ← You are here
├── docs/
│   ├── architecture/                  ← Deep-dive architecture docs
│   └── glossary.md                    ← SPIFFE/SPIRE terminology
├── level-100-foundations/
│   ├── 01-concepts/                   ← Theory + diagrams
│   ├── 02-local-setup/                ← kind + SPIRE local install
│   └── 03-svid-lab/                   ← Hands-on SVID exploration
├── level-200-azure/
│   ├── 01-infrastructure/             ← Bicep + Terraform for Azure
│   ├── 02-spire-aks/                  ← SPIRE Helm deployment on AKS
│   ├── 03-mtls-demo/                  ← Sample app with mTLS
│   └── 04-workload-registration/      ← Registration patterns
├── level-300-advanced/
│   ├── 01-keyvault-ca/                ← Azure Key Vault as upstream CA
│   ├── 02-oidc-federation/            ← SPIFFE → Azure Workload Identity
│   ├── 03-multi-cluster/              ← Cross-cluster federation
│   └── 04-envoy-mtls/                 ← Transparent mTLS with Envoy
└── scripts/                           ← Helper scripts
```

---

## 💰 Azure Cost Estimate

| Scenario | Resources | Est. Monthly Cost |
|----------|-----------|------------------|
| Level 200 only | 1x AKS (3× B2s) + ACR Basic | ~$80–100 |
| Level 200 + 300 | Above + Key Vault + 2nd AKS | ~$160–200 |
| With spot nodes | Same as above, spot VMs | ~$50–70 |

> 💡 **Tip:** Use `az aks nodepool add --spot` and Azure Dev/Test subscriptions to minimize costs. Always run `./scripts/teardown.sh` when done.

---

## 📚 Learning Path

```
START HERE
    │
    ▼
[L100-01] Read concepts & architecture
    │
    ▼
[L100-02] Run SPIRE locally with kind
    │
    ▼
[L100-03] Explore SVIDs — inspect certs, fetch JWTs
    │
    ▼
[L200-01] Provision AKS + supporting Azure resources
    │
    ▼
[L200-02] Deploy SPIRE on AKS with Helm
    │
    ▼
[L200-03] Deploy mTLS demo app — see zero-trust in action
    │
    ▼
[L200-04] Workload registration patterns
    │
    ▼
[L300-01] Plug in Azure Key Vault as your root CA
    │
    ▼
[L300-02] Use SPIFFE OIDC → get Azure tokens, no secrets!
    │
    ▼
[L300-03] Federate two AKS clusters
    │
    ▼
[L300-04] Add Envoy for transparent mTLS
    │
    ▼
  DONE — You're running production-grade workload identity! 🎉
```

---

## 🤝 Contributing

Contributions welcome! See [CONTRIBUTING.md](CONTRIBUTING.md).

---

## 📖 References

- [SPIFFE Specification](https://github.com/spiffe/spiffe)
- [SPIRE Documentation](https://spiffe.io/docs/latest/)
- [SPIRE GitHub](https://github.com/spiffe/spire)
- [SPIRE Tutorials (Official)](https://github.com/spiffe/spire-tutorials)
- [CNCF SPIFFE/SPIRE Project](https://www.cncf.io/projects/spiffe-spire/)
- [Azure Workload Identity](https://azure.github.io/azure-workload-identity/)
