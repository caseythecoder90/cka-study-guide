# Security commands

Chapters: [07-01 Kubernetes security primitives](../07-security/01-kubernetes-security-primitives.md).

## What the API server uses

```bash
grep -E 'authorization-mode|client-ca-file|token-auth-file|oidc|authentication' /etc/kubernetes/manifests/kube-apiserver.yaml
ls /etc/kubernetes/pki/                        # cluster CA and component certificates
```

## Who am I, what may I do

```bash
k auth whoami                                  # user name and groups as the API server sees them
k auth can-i create deployments                # yes / no
k auth can-i --list                            # everything allowed in this namespace
k auth can-i get pods --as jane                # check for another user
k auth can-i get pods --as system:serviceaccount:dev:builder
```
