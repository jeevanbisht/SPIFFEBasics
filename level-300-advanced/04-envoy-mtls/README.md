# Level 300 — Module 04: Transparent mTLS with Envoy

## 🎯 Objectives

- Deploy Envoy as a sidecar alongside your application
- Configure Envoy to use SPIFFE SVIDs via SDS (Secret Discovery Service)
- Achieve mTLS between services WITHOUT changing your application code
- Understand how Istio/Linkerd use SPIFFE under the hood

---

## Why Envoy + SPIFFE?

In Modules 02-03, the application code itself calls the SPIFFE Workload API and manages TLS. This works but requires:
- SPIFFE-aware code in every service
- Language-specific SPIFFE client libraries
- Developer knowledge of SPIFFE/SVID concepts

**With Envoy sidecars:**
```
Your app speaks plain HTTP → Envoy intercepts → Envoy does mTLS
                                  │
                                  │ Fetches X.509-SVID from SPIRE Agent via SDS
                                  │ Presents SVID to peer Envoy
                                  │ Verifies peer's SVID using trust bundle
                                  │
                            Your app code never touches a certificate
```

This is exactly how **Istio** and **Linkerd** work — they're SPIFFE on top of Envoy (or their own proxy).

---

## Architecture

```
┌─────────────────────────────────────────────────────────┐
│  Pod: frontend                                          │
│  ┌───────────────┐    HTTP     ┌──────────────────────┐│
│  │  App Container│────────────►│  Envoy Sidecar       ││
│  │  (plain HTTP) │◄────────────│                      ││
│  └───────────────┘             │  - Fetches SVID      ││
│                                │    via SDS from SPIRE││
│                                │  - Presents SVID     ││
│                                │  - mTLS to peer Envoy││
│                                └──────────────────────┘│
└──────────────────────────────────────┬──────────────────┘
                              mTLS (SPIFFE SVIDs)
┌─────────────────────────────────────┬──────────────────┐
│  Pod: backend                       ▼                  │
│  ┌───────────────┐    HTTP     ┌──────────────────────┐│
│  │  App Container│◄────────────│  Envoy Sidecar       ││
│  │  (plain HTTP) │────────────►│                      ││
│  └───────────────┘             │  - Fetches SVID      ││
│                                │    via SDS from SPIRE││
│                                │  - Verifies peer     ││
│                                │  - Enforces authz    ││
│                                └──────────────────────┘│
└─────────────────────────────────────────────────────────┘
```

---

## Step 1: Understanding Envoy SDS

Envoy's Secret Discovery Service (SDS) allows it to dynamically fetch TLS certificates:

```yaml
# Envoy TLS context (simplified):
transport_socket:
  name: envoy.transport_sockets.tls
  typed_config:
    "@type": type.googleapis.com/envoy.extensions.transport_sockets.tls.v3.DownstreamTlsContext
    common_tls_context:
      tls_certificate_sds_secret_configs:
        - name: "spiffe://prod.spiffe-tutorial.io/ns/demo/sa/backend"
          sds_config:
            api_config_source:
              api_type: GRPC
              grpc_services:
                - envoy_grpc:
                    cluster_name: spire_agent   # Points to agent Unix socket
      validation_context_sds_secret_config:
        name: "spiffe://prod.spiffe-tutorial.io"  # Trust domain bundle
        sds_config:
          api_config_source:
            api_type: GRPC
            grpc_services:
              - envoy_grpc:
                  cluster_name: spire_agent
```

SPIRE Agent implements SDS — Envoy connects to it and gets certificates dynamically.

---

## Step 2: Deploy SPIRE Agent with SDS Support

The SPIRE Agent already supports SDS via its Unix socket. We just need to configure Envoy to use it.

```bash
# Verify SPIRE Agent has the SDS endpoint
kubectl -n spire-system exec -it $(kubectl -n spire-system get pod -l app=spire-agent -o name | head -1) -- \
  /opt/spire/bin/spire-agent api fetch x509 -socketPath /run/spire/sockets/agent.sock
# If this works, SDS will work too (same socket)
```

---

## Step 3: Configure Envoy as a Sidecar

```bash
# Create ConfigMap with Envoy configuration
kubectl apply -f k8s/envoy-config.yaml

# Deploy the app with Envoy sidecar injected
kubectl apply -f k8s/demo-with-envoy.yaml

# Watch both containers start
kubectl -n demo get pods -l app=frontend-envoy -w
# Expected: 2/2 Running (app container + envoy sidecar)
```

---

## Step 4: Verify Transparent mTLS

```bash
# The app container now speaks plain HTTP — Envoy handles all TLS
FRONTEND_POD=$(kubectl -n demo get pod -l app=frontend-envoy -o name | head -1)

# Call the backend — this triggers Envoy-to-Envoy mTLS transparently
kubectl -n demo exec -it "${FRONTEND_POD}" -c app -- \
  curl http://backend-envoy.demo.svc.cluster.local:8080/orders
# ← Uses plain HTTP within the pod; Envoy upgrades to mTLS externally

# Check Envoy's stats to confirm mTLS is active
kubectl -n demo exec -it "${FRONTEND_POD}" -c envoy -- \
  curl -s http://localhost:9901/stats | grep -E "ssl.handshake|ssl.fail"
# ssl.handshake: 3       ← Successful mTLS handshakes
# ssl.connection_error: 0 ← No failures
```

---

## Step 5: Envoy Authorization Policy

Envoy can also enforce **authorization** based on SPIFFE IDs:

```yaml
# envoy-config.yaml — RBAC filter
http_filters:
  - name: envoy.filters.http.rbac
    typed_config:
      "@type": type.googleapis.com/envoy.extensions.filters.http.rbac.v3.RBAC
      rules:
        action: ALLOW
        policies:
          "allow-frontend-only":
            permissions:
              - url_path: { path: { prefix: "/orders" } }
            principals:
              - authenticated:
                  principal_name:
                    exact: "spiffe://prod.spiffe-tutorial.io/ns/demo/sa/frontend"
                    # ← Only the frontend's SPIFFE ID can access /orders
```

This gives you **L7 authorization based on cryptographic workload identity** — no IP rules, no API keys.

---

## Comparison: Direct SPIFFE vs Envoy Sidecar

| Aspect | Direct SPIFFE in App Code | Envoy Sidecar |
|--------|--------------------------|---------------|
| App code changes | Required | None |
| Language support | Needs SPIFFE library | Any language |
| mTLS transparency | Manual | Automatic |
| Authorization policy | Custom code | Envoy RBAC |
| Observability | Custom | Envoy stats/traces |
| Used by | Custom apps | Istio, Linkerd, Consul Connect |
| Overhead | Minimal | ~25MB RAM per sidecar |

---

## Connection to Service Meshes

**Istio** is essentially:
- SPIRE (or its own CA called Citadel/istiod) for certificate issuance
- Envoy (called "Envoy proxy" or "sidecar") for transparent mTLS
- Istio control plane for policy distribution

After this module, you understand **how service meshes work internally!**

```
Istio = SPIFFE-compatible CA + Envoy SDS + Kubernetes admission controller
         ↑ You just built this manually ↑
```

---

## Envoy Config Reference

```yaml
# Cluster definition for SPIRE Agent SDS
clusters:
  - name: spire_agent
    connect_timeout: 0.25s
    http2_protocol_options: {}
    load_assignment:
      cluster_name: spire_agent
      endpoints:
        - lb_endpoints:
            - endpoint:
                address:
                  pipe:
                    path: /run/spire/sockets/agent.sock  # ← Same Unix socket
```

---

## ✅ Level 300 Complete!

You've now mastered:
1. **Key Vault CA** — enterprise PKI integration with HSM protection
2. **OIDC Federation** — workloads access Azure with SPIFFE identities, zero secrets
3. **Multi-cluster federation** — cross-cluster workload identity
4. **Envoy mTLS** — transparent zero-trust networking

---

## 🎉 Congratulations — You're Running Production-Grade Workload Identity!

```
What you've built:
─────────────────────────────────────────────────────────────
✅ SPIRE Server on AKS (with Azure Disk persistence)
✅ SPIRE Agents on every node (k8s_psat attestation)
✅ Azure Key Vault as root CA (HSM-protected, audited)
✅ mTLS demo app (no passwords, auto-rotating certs)
✅ OIDC federation (workloads → Azure tokens, zero secrets)
✅ Cross-cluster federation (multi-cluster identity)
✅ Envoy transparent mTLS (zero app code changes)

Security properties:
─────────────────────────────────────────────────────────────
✅ Every workload has a cryptographically provable identity
✅ No shared secrets, no long-lived credentials anywhere
✅ Certificates rotate automatically every hour
✅ Unauthorized workloads cannot connect (no cert = no access)
✅ Root CA key never leaves Azure Key Vault
✅ Every CA operation is audited in Azure Monitor
```

## What's Next?

- Explore [SPIRE's OPA integration](https://github.com/open-policy-agent/opa) for fine-grained authorization
- Look into [Tornjak](https://github.com/spiffe/tornjak) — a management UI for SPIRE
- Study [CNCF TAG Security's SPIFFE/SPIRE whitepaper](https://github.com/cncf/tag-security)
- Contribute to the [SPIFFE community](https://spiffe.io/community/)
