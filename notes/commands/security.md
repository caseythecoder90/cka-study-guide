# Security commands

Chapters: [07-01 Kubernetes security primitives](../07-security/01-kubernetes-security-primitives.md), [07-02 Authentication](../07-security/02-authentication.md).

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

## Static token file

```bash
# CSV: token,user,uid[,"group1,group2"]; API server flag + volumeMount + hostPath volume
grep token-auth-file /etc/kubernetes/manifests/kube-apiserver.yaml
curl -k https://<control-plane-ip>:6443/api/v1/namespaces/default/pods -H "Authorization: Bearer <token>"
k config set-credentials user10 --token=<token>
k get pods --user=user10
```

## Users vs ServiceAccounts

```bash
k create serviceaccount builder                # ServiceAccounts are objects
k get serviceaccounts -A
# users are not: there is no "k create user" or "k get users"
```
