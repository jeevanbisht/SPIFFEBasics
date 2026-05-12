# Level 100 — Module 03: SVID Exploration Lab

## 🎯 Learning Objectives

- Decode and analyze a real X.509-SVID certificate
- Understand every field in an X.509-SVID
- Decode and validate a JWT-SVID
- Observe automatic SVID rotation
- Test mTLS between two workloads using SVIDs

---

## Prerequisites

Complete [Module 02 — Local Setup](../02-local-setup/README.md) and have SPIRE running.

---

## Lab 1: Deep Dive into X.509-SVID

### 1.1 Fetch and Save the SVID

```bash
# Exec into the test workload
kubectl exec -it test-workload -- bash

# Inside the pod — fetch the X.509 SVID and write to files
/opt/spire/bin/spire-agent api fetch x509 \
  -socketPath /run/spire/sockets/agent.sock \
  -write /tmp/

# Files written:
# /tmp/svid.0.pem      ← The certificate (public key + SPIFFE ID)
# /tmp/svid.0.key.pem  ← The private key (kept secret by workload)
# /tmp/bundle.0.pem    ← The CA trust bundle
```

### 1.2 Dissect the Certificate

```bash
# Full certificate dump
openssl x509 -in /tmp/svid.0.pem -text -noout

# Key things to look for:
echo "=== SPIFFE ID (in SAN URI field) ==="
openssl x509 -in /tmp/svid.0.pem -text -noout | grep -A3 "Subject Alternative Name"

echo ""
echo "=== Validity Window ==="
openssl x509 -in /tmp/svid.0.pem -text -noout | grep -E "Not Before|Not After"

echo ""
echo "=== Issuer (SPIRE Server CA) ==="
openssl x509 -in /tmp/svid.0.pem -text -noout | grep "Issuer:"

echo ""
echo "=== Key Usage ==="
openssl x509 -in /tmp/svid.0.pem -text -noout | grep -A2 "Key Usage"

echo ""
echo "=== Signature Algorithm ==="
openssl x509 -in /tmp/svid.0.pem -text -noout | grep "Signature Algorithm"
```

**Expected output analysis:**
```
Subject Alternative Name:
    URI:spiffe://example.org/ns/default/sa/default   ← SPIFFE ID here!
                                                         NOT in CN or Subject

Not Before: 2024-01-15 10:00:00 GMT
Not After : 2024-01-15 11:00:00 GMT                  ← 1 hour TTL!

Issuer: O=SPIFFE Tutorial                             ← Signed by SPIRE Server CA

Key Usage: Digital Signature, Key Encipherment       ← Can be used for TLS
Extended Key Usage: TLS Web Server, TLS Web Client   ← Both server AND client!

Signature Algorithm: ecdsa-with-SHA256               ← EC P-256 (fast + secure)
```

### 1.3 Verify the SVID Against the Trust Bundle

```bash
# The trust bundle is the CA cert. Let's verify our SVID is signed by it:
openssl verify -CAfile /tmp/bundle.0.pem /tmp/svid.0.pem
# Expected: /tmp/svid.0.pem: OK

# Inspect the trust bundle itself:
echo "=== Trust Bundle (CA Certificate) ==="
openssl x509 -in /tmp/bundle.0.pem -text -noout | grep -E "Subject:|Issuer:|Not Before|Not After|CA:TRUE"
# Note: CA:TRUE means this is a Certificate Authority cert
```

### 1.4 Compare SVID vs Regular TLS Cert

```bash
# Generate a regular self-signed cert for comparison
openssl req -x509 -newkey rsa:2048 -keyout /tmp/regular.key -out /tmp/regular.pem \
  -days 365 -nodes -subj "/CN=myservice.example.com"

echo "=== Regular cert SAN field ==="
openssl x509 -in /tmp/regular.pem -text -noout | grep -A3 "Subject Alternative Name"
# ← DNS name, not spiffe:// URI

echo "=== Regular cert Subject ==="
openssl x509 -in /tmp/regular.pem -text -noout | grep "Subject:"
# ← Has CN=myservice.example.com

echo "=== SPIRE SVID Subject ==="
openssl x509 -in /tmp/svid.0.pem -text -noout | grep "Subject:"
# ← Empty or minimal — identity is ONLY in the SAN URI!
```

**Key insight:** In SPIFFE X.509-SVIDs, the workload identity lives exclusively in the SAN URI field. The Subject field is intentionally empty or minimal. This prevents hostname confusion attacks.

---

## Lab 2: JWT-SVID Deep Dive

### 2.1 Fetch a JWT-SVID

```bash
# Fetch JWT for a specific audience (the intended recipient service)
JWT=$(/opt/spire/bin/spire-agent api fetch jwt \
  -socketPath /run/spire/sockets/agent.sock \
  -audience "inventory-service" \
  -format json 2>/dev/null | python3 -c "
import json, sys
data = json.load(sys.stdin)
print(data['svids'][0]['svid'])
")

echo "Raw JWT: ${JWT}"
echo ""
```

### 2.2 Decode the JWT (Without Library)

```bash
# A JWT has 3 parts: header.payload.signature (base64url encoded)
HEADER=$(echo $JWT | cut -d'.' -f1)
PAYLOAD=$(echo $JWT | cut -d'.' -f2)
SIGNATURE=$(echo $JWT | cut -d'.' -f3)

# Decode header
echo "=== JWT Header ==="
echo "${HEADER}==" | base64 -d 2>/dev/null | python3 -m json.tool

# Decode payload
echo "=== JWT Payload ==="
echo "${PAYLOAD}==" | base64 -d 2>/dev/null | python3 -m json.tool
```

**Expected output:**
```json
// Header:
{
  "alg": "RS256",   // or "ES256"
  "typ": "JWT",
  "kid": "..."      // Key ID - which signing key was used
}

// Payload:
{
  "sub": "spiffe://example.org/ns/default/sa/default",  ← SPIFFE ID!
  "aud": ["inventory-service"],                          ← Specific audience
  "exp": 1700003600,                                     ← Expires in ~5 min
  "iat": 1700000000,                                     ← Issued at
  "iss": "https://..."                                   ← SPIRE Server
}
```

### 2.3 JWT vs X.509-SVID Comparison

| Property | X.509-SVID | JWT-SVID |
|----------|-----------|---------|
| **Format** | PEM certificate + private key | Compact JWT string |
| **Used for** | mTLS (transport layer) | Authorization headers |
| **Rotation** | Automatic via Workload API watch | Must be re-fetched |
| **TTL** | 1 hour (configurable) | 5 minutes (configurable) |
| **Can act as both client & server** | ✅ Yes | ❌ No |
| **Libraries needed** | Standard TLS libraries | JWT libraries |

---

## Lab 3: Watch SVID Rotation in Real Time

### 3.1 Shorten TTL for Demo (Optional)

In a second terminal, create a new registration entry with a very short TTL:

```bash
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -parentID "spiffe://example.org/spire/agent/k8s_psat/spiffe-lab/$(kubectl -n spire exec -it spire-server-0 -- /opt/spire/bin/spire-server agent list -format json 2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print(d[0]['id']['path'].split('/')[-1])" 2>/dev/null | tr -d '\r')" \
    -spiffeID "spiffe://example.org/short-lived-demo" \
    -selector "k8s:ns:default" \
    -ttl 60  # 60-second TTL for demo purposes
```

### 3.2 Watch the Rotation

```bash
# Inside the test-workload pod — watch the SVID expiry time change
watch -n5 '/opt/spire/bin/spire-agent api fetch x509 \
  -socketPath /run/spire/sockets/agent.sock 2>&1 | grep -E "SPIFFE ID|Valid Until"'

# You'll see the "Valid Until" timestamp advance every ~30 seconds (50% of TTL)
# SPIRE rotates SVIDs at halfway through their lifetime
```

### 3.3 Observe the Rotation in SPIRE Logs

```bash
# In another terminal, watch agent logs for rotation events
kubectl -n spire logs -f -l app=spire-agent | grep -i "svid\|rotat\|renew"
```

---

## Lab 4: Two-Workload mTLS

### 4.1 Deploy Two Services

```bash
# Exit the test-workload pod and run from your host terminal:
kubectl apply -f labs/two-workload-demo.yaml
```

This deploys:
- `service-a` — the "client" (e.g., payment service)
- `service-b` — the "server" (e.g., inventory service)
- Each has its own registration entry with a unique SPIFFE ID

### 4.2 Observe mTLS Handshake

```bash
# Exec into service-a
kubectl exec -it service-a -- bash

# Fetch service-a's SVID
/opt/spire/bin/spire-agent api fetch x509 \
  -socketPath /run/spire/sockets/agent.sock \
  -write /tmp/

# The trust bundle allows service-a to verify service-b's cert
# In a real app, the TLS library handles this — here we simulate it with openssl s_client
# (See the demo app in Level 200 for a real code implementation)
```

---

## Lab 5: Understanding the Trust Bundle

### 5.1 What's in the Trust Bundle?

```bash
kubectl exec -it test-workload -- bash

# The trust bundle is the CA cert(s) for our trust domain
# Every workload gets it alongside their SVID
cat /tmp/bundle.0.pem

# How many CA certs are in the bundle?
grep -c "BEGIN CERTIFICATE" /tmp/bundle.0.pem

# Inspect it
openssl x509 -in /tmp/bundle.0.pem -text -noout | \
  grep -E "Subject:|Issuer:|Not Before|Not After|CA:TRUE|pathlen"
```

### 5.2 Trust Bundle Rotation

When SPIRE Server's CA cert is renewed:
1. A new CA cert is added to the trust bundle
2. All agents receive the updated bundle
3. Both old and new CA certs are in the bundle (overlap period)
4. After overlap, old CA cert is removed

This ensures **zero-downtime CA rotation**.

```bash
# Watch the bundle from SPIRE Server perspective
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server bundle show

# The bundle ID changes when the CA rotates:
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server bundle show -format spiffe
```

---

## Lab 6: Registration Entry Selectors

### 6.1 Experiment with Different Selectors

Create entries with increasingly specific selectors:

```bash
# Very broad — any pod in default namespace
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -parentID "spiffe://example.org/k8s-agent" \
    -spiffeID "spiffe://example.org/broad/any-default" \
    -selector "k8s:ns:default"

# Specific — namespace + service account
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -parentID "spiffe://example.org/k8s-agent" \
    -spiffeID "spiffe://example.org/specific/frontend" \
    -selector "k8s:ns:frontend" \
    -selector "k8s:sa:frontend-svc"  # AND condition

# Very specific — specific pod label
kubectl -n spire exec -it spire-server-0 -- \
  /opt/spire/bin/spire-server entry create \
    -parentID "spiffe://example.org/k8s-agent" \
    -spiffeID "spiffe://example.org/very-specific/web-pod" \
    -selector "k8s:ns:default" \
    -selector "k8s:pod-label:version:stable"
```

### 6.2 Multiple SVIDs for One Workload

A workload can match multiple registration entries and receive multiple SVIDs:

```bash
# A workload in namespace=default + sa=default matches BOTH entries above
# SPIRE will return all matching SVIDs:
kubectl exec -it test-workload -- \
  /opt/spire/bin/spire-agent api fetch x509 \
    -socketPath /run/spire/sockets/agent.sock

# Look for "Received N svids" in the output — you may see multiple!
```

---

## 🧪 Challenge Exercises

1. **Selector Challenge:** Create a registration entry that only matches a specific container name. Verify it works.

2. **Short TTL Observation:** Create an entry with a 30-second TTL. Use `watch` to observe the certificate thumbprint change as it rotates.

3. **Audience Restriction:** Fetch a JWT-SVID for audience `service-b`. Then try to use it with audience `service-c` — it should be rejected. (Implement a simple validator using Python's `jwt` library.)

4. **Bundle Federation Preview:** Export your trust bundle and inspect its JSON format. This is what gets shared when federating with another SPIRE deployment.

---

## ✅ Module Complete

You now understand:
- The internal structure of X.509-SVIDs and JWT-SVIDs
- How trust bundles work and why they matter
- How SVID rotation happens automatically
- How selectors control workload identity assignment

---

## ▶️ Next: [Level 200 — Azure Deployment](../../level-200-azure/README.md)
