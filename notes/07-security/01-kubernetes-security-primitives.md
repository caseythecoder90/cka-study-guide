# 01 — Kubernetes Security Primitives

Securing a cluster happens in layers. This chapter maps them; the rest of section 7 covers each one.

| Layer | What protects it | Chapter |
|---|---|---|
| **The hosts** | No root login, no password SSH (keys only), patched OS, firewall. If a node is compromised, everything on it is | Outside Kubernetes |
| **Access to the API server** | Authentication (who are you?) and authorization (what may you do?) | Authentication, RBAC |
| **Traffic between components** | TLS certificates on every connection | TLS, certificates |
| **Pod to Pod traffic** | NetworkPolicies | NetworkPolicies |
| **What a container may do** | Security contexts, image sources, Secrets | Security contexts, image security |

---

## 1. The API server is the front door

Everything goes through the kube-apiserver: `kubectl`, the other control plane components, kubelets, controllers, and anything calling the API directly. So the first line of defence is controlling that access. Every request passes through three checks in order ([02-05](../02-core-concepts/05-kube-apiserver.md)):

| Step | Question | Failure |
|---|---|---|
| **Authentication** | Who is calling? | `401 Unauthorized` |
| **Authorization** | May they do this action on this resource? | `403 Forbidden` |
| **Admission** | Is the request itself acceptable (and should it be changed)? | Rejected with the controller's message |

## 2. Authentication: who can access?

Kubernetes has **no User objects**. A human user is just a name the API server trusts from a credential. Machines (Pods, controllers) use **ServiceAccounts**, which are real objects.

| Method | How it works | Set on the API server |
|---|---|---|
| **X.509 client certificates** | The certificate's CN is the user, O the groups. kubeadm's `admin.conf` uses one | `--client-ca-file` |
| **ServiceAccount tokens** | Short-lived signed tokens mounted into Pods | `--service-account-key-file`, on by default |
| **OIDC** | Tokens from an identity provider (Keycloak, Dex, Azure AD, ...) | `--oidc-*` flags or `--authentication-config` |
| **Webhook** | The API server asks an external service whether a token is valid | `--authentication-token-webhook-config-file` |
| **Static token file** | A CSV of tokens. Not for production: changes need an API server restart | `--token-auth-file` |

The course lists "LDAP". Kubernetes can't talk to LDAP itself: you connect it through an OIDC provider or a webhook that checks LDAP. The **static password file** (basic auth) the older course material shows was **removed in 1.19**.

## 3. Authorization: what can they do?

| Mode | Decides by |
|---|---|
| **RBAC** | Roles and bindings: the normal way |
| **Node** | Lets each kubelet read only what its own Pods need |
| **ABAC** | A policy file of attribute rules. Legacy; changes need a restart |
| **Webhook** | An external service decides |
| `AlwaysAllow` / `AlwaysDeny` | Testing only |

Set with `--authorization-mode`; kubeadm uses `Node,RBAC`. Modes are checked in order; the first one that allows or denies decides. Node and RBAC never deny, they only allow or pass to the next, so a request no mode allows gets a 403.

## 4. TLS between components

Every connection to and from the API server is TLS with certificates: etcd, the kubelets, the scheduler, the controller manager, kube-proxy and `kubectl`. kubeadm creates them all under `/etc/kubernetes/pki/` from one cluster CA (plus a separate etcd CA).

## 5. NetworkPolicies

By default **every Pod can reach every other Pod** in the cluster. A NetworkPolicy restricts that by labels. It only works if the CNI plugin enforces it: Calico and Cilium do, Flannel doesn't.

---

## Find out what a cluster uses

```bash
grep -E 'authorization-mode|client-ca-file|token-auth-file|oidc|authentication' \
  /etc/kubernetes/manifests/kube-apiserver.yaml
k auth whoami                      # who the API server thinks you are, and your groups
k auth can-i create deployments    # yes / no for the current user
k auth can-i --list                # everything you may do in this namespace
ls /etc/kubernetes/pki/            # the cluster's certificates
k get networkpolicy -A
```

## Exam angle

- This lecture is an overview; the tasks come from the chapters it introduces: certificates and CSRs, kubeconfig, RBAC, ServiceAccounts, NetworkPolicies.
- **"Which authorization modes are enabled?"**: read `--authorization-mode` in `kube-apiserver.yaml`.
- **Testing access:** `k auth can-i <verb> <resource> --as <user>` (or `--as system:serviceaccount:<ns>:<name>`) is the fastest way to verify any RBAC task.
- **Trap:** a 401 is an authentication problem (wrong or expired credential); a 403 is authorization (authenticated, but no permission). Fix the right one.

## References

- [Controlling access to the Kubernetes API](https://kubernetes.io/docs/concepts/security/controlling-access/) — the authentication → authorization → admission pipeline
- [Authenticating](https://kubernetes.io/docs/reference/access-authn-authz/authentication/) — "Authentication strategies" (X.509, tokens, OIDC, webhook)
- [Authorization](https://kubernetes.io/docs/reference/access-authn-authz/authorization/) — "Authorization modes" and `kubectl auth can-i`

## Related notes

- CKAD: [Security primitives](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/01-security-primitives.md) — the developer's view
