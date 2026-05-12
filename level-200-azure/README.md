# Level 200 — Azure Deployment

Welcome to Level 200. You'll move SPIRE from your local machine onto Azure Kubernetes Service (AKS) and add a real demo application using mTLS.

## What You'll Build

```
Azure Subscription
└── Resource Group: rg-spiffe-tutorial
    ├── AKS Cluster: aks-spiffe-prod
    │   ├── System node pool (3× Standard_B2s)
    │   │
    │   ├── spire namespace
    │   │   ├── spire-server (StatefulSet)
    │   │   │   └── Persistent disk (Azure Disk)
    │   │   └── spire-agent (DaemonSet)
    │   │
    │   └── demo namespace
    │       ├── frontend (Deployment) ← has SPIFFE ID, sends mTLS
    │       └── backend  (Deployment) ← has SPIFFE ID, verifies mTLS
    │
    ├── Azure Container Registry: acrspiffe<uid>
    └── Azure Key Vault: kv-spiffe-<uid>  (used in Level 300)
```

## Modules

| # | Module | What You'll Do |
|---|--------|---------------|
| [01](./01-infrastructure/) | Azure Infrastructure | Provision AKS + ACR + Key Vault with Bicep/Terraform |
| [02](./02-spire-aks/) | SPIRE on AKS | Deploy SPIRE with Helm, production-ready config |
| [03](./03-mtls-demo/) | mTLS Demo App | Real app with mutual TLS using SPIFFE SVIDs |
| [04](./04-workload-registration/) | Workload Registration | Registration patterns for real-world deployments |

## Prerequisites

- Completed Level 100 (especially concepts — you'll need them!)
- Azure CLI installed and logged in: `az login`
- Helm v3.x: `brew install helm` or [docs](https://helm.sh/docs/intro/install/)
- Azure subscription with Contributor role

## Cost Estimate

| Resources | Estimated Monthly |
|-----------|------------------|
| AKS (3× Standard_B2s nodes) | ~$70 |
| Azure Disk (32GB for SPIRE) | ~$3 |
| ACR Basic | ~$5 |
| Azure Key Vault (Level 300 prep) | ~$1 |
| **Total** | **~$80/month** |

> 💡 Use `az aks stop --name aks-spiffe-prod --resource-group rg-spiffe-tutorial` to stop the cluster when not in use (saves ~90% cost). Run `./scripts/start-cluster.sh` to resume.

## ▶️ Start Here: [01 — Azure Infrastructure](./01-infrastructure/README.md)
