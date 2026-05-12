# Level 200 — Module 04: Workload Registration Patterns

## 🎯 Objectives

- Understand all workload registration strategies
- Implement automatic registration with SPIRE Controller Manager
- Handle common real-world registration patterns
- Manage registration entries at scale

---

## Three Ways to Register Workloads

### Strategy 1: Manual via CLI (Development/Learning)

```bash
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -spiffeID "spiffe://prod.spiffe-tutorial.io/ns/demo/sa/frontend" \
    -parentID "spiffe://prod.spiffe-tutorial.io/spire/agent/k8s_psat/aks-spiffe-prod/..." \
    -selector "k8s:ns:demo" \
    -selector "k8s:sa:frontend"
```
✅ Good for: learning, one-off registration  
❌ Bad for: automation, GitOps, scale

### Strategy 2: Kubernetes CRDs via SPIRE Controller Manager (Recommended)

SPIRE Controller Manager watches Kubernetes objects and automatically creates registration entries using `ClusterSPIFFEID` CRDs:

```yaml
# entries/cluster-spiffe-id.yaml
apiVersion: spire.spiffe.io/v1alpha1
kind: ClusterSPIFFEID
metadata:
  name: default-workload-identity
spec:
  # Apply to all pods NOT in system namespaces
  namespaceSelector:
    matchExpressions:
      - key: kubernetes.io/metadata.name
        operator: NotIn
        values: ["kube-system", "spire-system"]
  podSelector: {}  # All pods
  
  # SPIFFE ID template — uses Go templates with pod metadata
  spiffeIDTemplate: "spiffe://prod.spiffe-tutorial.io/ns/{{ .PodMeta.Namespace }}/sa/{{ .PodSpec.ServiceAccountName }}"
  ttl: "1h"
```

Apply this and every pod in your cluster gets a SPIFFE ID automatically!

### Strategy 3: Pod Annotation-Driven Registration

```yaml
# In your pod spec (or Deployment template):
metadata:
  annotations:
    spiffe.io/spiffe-id: "spiffe://prod.spiffe-tutorial.io/workload/payment-processor"
    spiffe.io/ttl: "30m"
    spiffe.io/dns-name: "payment-processor.internal"
```

---

## Pattern 1: Namespace-Based Identity (Simple)

All pods in a namespace share the same SPIFFE ID template:

```yaml
apiVersion: spire.spiffe.io/v1alpha1
kind: ClusterSPIFFEID
metadata:
  name: payments-namespace
spec:
  namespaceSelector:
    matchLabels:
      team: payments
  podSelector: {}
  spiffeIDTemplate: "spiffe://prod.spiffe-tutorial.io/team/payments/{{ .PodMeta.Name }}"
  ttl: "1h"
```

```bash
# Apply it
kubectl apply -f entries/namespace-based.yaml

# Watch entries appear automatically
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show | grep payments
```

---

## Pattern 2: Service Account-Based Identity (Standard)

The most common pattern — identity maps to service account:

```yaml
# One entry per service account
apiVersion: spire.spiffe.io/v1alpha1
kind: ClusterSPIFFEID
metadata:
  name: service-account-based
spec:
  namespaceSelector:
    matchExpressions:
      - key: kubernetes.io/metadata.name
        operator: NotIn
        values: ["kube-system", "spire-system", "kube-public"]
  podSelector: {}
  spiffeIDTemplate: "spiffe://prod.spiffe-tutorial.io/ns/{{ .PodMeta.Namespace }}/sa/{{ .PodSpec.ServiceAccountName }}"
  ttl: "1h"
```

This is the **default and recommended** pattern:
- `frontend` SA → `spiffe://prod.spiffe-tutorial.io/ns/demo/sa/frontend`
- `backend` SA → `spiffe://prod.spiffe-tutorial.io/ns/demo/sa/backend`
- `db-proxy` SA → `spiffe://prod.spiffe-tutorial.io/ns/data/sa/db-proxy`

---

## Pattern 3: Fine-Grained Label-Based Identity

For services with very specific security requirements:

```yaml
# Only pods with specific labels get privileged identity
apiVersion: spire.spiffe.io/v1alpha1
kind: ClusterSPIFFEID
metadata:
  name: privileged-workloads
spec:
  namespaceSelector:
    matchLabels:
      security-tier: high
  podSelector:
    matchLabels:
      spiffe-privileged: "true"
  spiffeIDTemplate: "spiffe://prod.spiffe-tutorial.io/privileged/{{ .PodSpec.ServiceAccountName }}"
  ttl: "30m"  # Shorter TTL for privileged identities
```

---

## Pattern 4: DNS SANs in SVIDs

Add DNS SANs to your SVID so it works with standard TLS validation:

```yaml
apiVersion: spire.spiffe.io/v1alpha1
kind: ClusterSPIFFEID
metadata:
  name: with-dns-sans
spec:
  namespaceSelector: {}
  podSelector:
    matchLabels:
      app: backend
  spiffeIDTemplate: "spiffe://prod.spiffe-tutorial.io/ns/{{ .PodMeta.Namespace }}/sa/{{ .PodSpec.ServiceAccountName }}"
  # DNS names added to the SVID's SAN field
  # Allows old TLS clients that don't understand spiffe:// URIs to verify the cert
  dnsNameTemplates:
    - "{{ .PodMeta.Name }}.{{ .PodMeta.Namespace }}.svc.cluster.local"
    - "backend.demo.svc.cluster.local"
  ttl: "1h"
```

---

## Pattern 5: Short-Lived SVIDs for Privileged Operations

```bash
# Create a registration entry with very short TTL for a sensitive workload
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -spiffeID "spiffe://prod.spiffe-tutorial.io/privileged/ca-rotation" \
    -parentID "spiffe://prod.spiffe-tutorial.io/spire/agent/k8s_psat/aks-spiffe-prod/..." \
    -selector "k8s:ns:privileged" \
    -selector "k8s:sa:ca-rotation-job" \
    -ttl 300  # 5-minute TTL — job-style workloads

# This limits the blast radius: a compromised cert is valid for at most 5 minutes
```

---

## Managing Entries at Scale

### List all entries
```bash
# Show all entries
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show

# Filter by SPIFFE ID prefix
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show -spiffeID "spiffe://prod.spiffe-tutorial.io/ns/demo/"

# Show as JSON for scripting
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show -format json | python3 -m json.tool
```

### Update an entry
```bash
# First get the entry ID
ENTRY_ID=$(kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show -format json | \
  python3 -c "import json,sys; e=json.load(sys.stdin); print([x['id'] for x in e if 'frontend' in x.get('spiffe_id','')][0])" 2>/dev/null | tr -d '\r')

# Update the TTL
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry update \
    -entryID "${ENTRY_ID}" \
    -ttl 7200  # Change to 2 hours
```

### Delete an entry
```bash
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry delete \
    -entryID "${ENTRY_ID}"
# Workloads will lose their SVID at next rotation interval
```

---

## GitOps with Registration Entries

For production, store registration entries in Git and apply via CI/CD:

```bash
# Export current entries to YAML (for backup/GitOps)
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry show -format json > entries/backup.json

# Re-import entries (e.g., after disaster recovery)
kubectl -n spire-system exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create -data /path/to/entries.json
```

Or use **SPIRE Controller Manager** with ClusterSPIFFEID CRDs — these are Kubernetes-native objects that can be stored in Git and managed with GitOps tools like ArgoCD or Flux.

---

## ✅ Module Complete

You now know how to:
- Register workloads manually (for debugging)
- Use ClusterSPIFFEID CRDs for automatic registration
- Apply different identity patterns for different security requirements
- Manage entries at scale

---

## ▶️ Next: [Level 300 — Advanced Scenarios](../../level-300-advanced/README.md)
