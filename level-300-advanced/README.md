# Level 300 — Advanced Scenarios

Welcome to Level 300. This level covers production-grade, real-world SPIFFE/SPIRE configurations on Azure.

## What You'll Build

| Module | Scenario | Business Value |
|--------|----------|---------------|
| [01](./01-keyvault-ca/) | Azure Key Vault as Upstream CA | Use corporate PKI — SPIRE signs with your Key Vault key |
| [02](./02-oidc-federation/) | SPIFFE OIDC → Azure AD | Workloads get Azure tokens with NO managed identities or secrets |
| [03](./03-multi-cluster/) | Cross-Cluster Federation | Two AKS clusters trust each other's SPIFFE identities |
| [04](./04-envoy-mtls/) | Envoy Sidecar mTLS | Transparent mTLS — your app code stays unchanged |

## Prerequisites

- Completed Level 200 (AKS cluster running, SPIRE deployed)
- Azure Key Vault provisioned (done in L200-01)
- Helm, kubectl, Azure CLI

## ▶️ Start Here: [01 — Azure Key Vault CA](./01-keyvault-ca/README.md)
