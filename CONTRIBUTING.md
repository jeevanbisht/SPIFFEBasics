# Contributing to the SPIFFE/SPIRE Azure Tutorial

Thank you for helping make this tutorial better! Whether you're fixing a typo, adding a new lab, or building a new module — contributions are welcome.

---

## What to Contribute

- **Bug fixes** — typos, broken commands, outdated API references
- **Lab improvements** — clearer explanations, better exercises
- **New scenarios** — additional Level 300 modules (e.g., HashiCorp Vault CA, SPIRE + Istio, AWS federation)
- **Platform extensions** — adapt Level 200 for EKS/GKE alongside AKS
- **Language examples** — Python, Go, Java SPIFFE library examples alongside Node.js

---

## Structure Rules

1. Each module lives in its own directory with a `README.md`
2. All scripts must have a shebang and be POSIX-compatible (`#!/usr/bin/env bash`)
3. Kubernetes manifests go in a `k8s/` subdirectory
4. Application code goes in `apps/<service-name>/`
5. Level numbers: 100 = no cloud, 200 = Azure required, 300 = advanced Azure

---

## Writing Style Guidelines

- **Explain the why before the how** — don't just show commands, explain what they do
- **Show expected output** — readers need to know if their output matches
- **Include troubleshooting** — what goes wrong and how to fix it
- **Link to SPIFFE spec** — when introducing concepts, link to the official spec

---

## Testing Your Contribution

Before submitting:

```bash
# Level 100 — test locally
cd level-100-foundations/02-local-setup
./prereqs-check.sh
./install-spire-local.sh

# Level 200 — test on real AKS (requires Azure subscription)
# Follow the README steps manually

# Lint shell scripts (if shellcheck is available)
find . -name "*.sh" -exec shellcheck {} \;

# Verify all README files have the right headers
grep -l "## 🎯" level-*/*/README.md
```

---

## Pull Request Checklist

- [ ] Tested all commands manually
- [ ] Included expected output for key commands
- [ ] Added troubleshooting section if applicable
- [ ] Updated the parent README's module table if adding a new module
- [ ] No hardcoded subscription IDs, tenant IDs, or secrets

---

## Questions?

Open a GitHub Discussion or Issue. We're happy to help!
