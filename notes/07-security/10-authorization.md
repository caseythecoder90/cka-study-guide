# 10 — Authorization

Authentication ([02](02-authentication.md)) answers *who are you*. **Authorization** answers *may you do this*. Every request carries a user, its groups, a verb, a resource (with its API group, [09](09-api-groups.md)) and a namespace. The authorizers compare these against their rules. If nothing allows the request, the answer is `403 Forbidden`.

The goal is **least privilege**: each person or program gets exactly what its job needs. A developer can manage Pods but not delete nodes; a monitoring bot can read but not change anything.

```text
Error from server (Forbidden): nodes "worker-2" is forbidden: User "developer" cannot delete resource "nodes" in API group "" at the cluster scope
```

That message names everything the authorizer checked: **user**, **verb**, **resource**, **API group**, **scope**. Read it before fixing anything.

---

## 1. Where groups come from

Groups aren't objects: there's no `kubectl create group`. A user's groups come from the **credential**, and the API server just trusts what it says. To put a user in `dev-users`:

| Credential | Where the group is set |
|---|---|
| Client certificate | **`O=`** in the subject: `openssl req -new -key jane.key -subj "/CN=jane/O=dev-users" -out jane.csr` ([05](05-generating-certificates.md), [07](07-certificates-api.md)). Several groups = several `O=` |
| Static token file | 4th column: `token,jane,uid1,"dev-users,qa"` ([02](02-authentication.md)) |
| OIDC token | A claim in the token, chosen with `--oidc-groups-claim` (managed in the identity provider) |
| ServiceAccount | Automatic: `system:serviceaccounts` and `system:serviceaccounts:<namespace>` |
| Anyone authenticated | Automatic: `system:authenticated` |

To change a certificate user's groups, issue a new certificate. Check what the API server sees with `k auth whoami` (or `--as jane --as-group dev-users` to test as someone else).

## 2. The modes

| Mode | How it decides | Changed by | Use |
|---|---|---|---|
| **Node** | Kubelets (`system:node:<name>` in `system:nodes`) get what their own node and Pods need | Nothing to configure | Always, with `NodeRestriction` admission |
| **ABAC** | Policy lines in a JSON file on the control-plane node | Editing the file + **restarting kube-apiserver** | Legacy; avoid |
| **RBAC** | Role and binding objects in the API | `kubectl`, takes effect immediately | The standard |
| **Webhook** | Sends a `SubjectAccessReview` to an external service (OPA, a cloud IAM) | That service | Central policy outside the cluster |
| **AlwaysAllow** | Allows everything | — | Testing only; the default if no mode is set |
| **AlwaysDeny** | Denies everything | — | Testing only |

### Node

A kubelet needs to read the Pods bound to its node, the Secrets, ConfigMaps and volumes those Pods use, Services, Endpoints and its own Node; and to write node status, Pod status and events. The Node authorizer grants exactly that, based on the identity in the kubelet's certificate (`CN=system:node:node01`, `O=system:nodes`, [04](04-tls-in-kubernetes.md)). A kubelet whose certificate has another name is not covered.

### ABAC: attributes in a file

Each line is one policy: *this subject* may act on *these attributes* (namespace, resource, API group).

```json
{"apiVersion": "abac.authorization.kubernetes.io/v1beta1", "kind": "Policy", "spec": {"user": "dev-user", "namespace": "*", "resource": "pods", "apiGroup": "*"}}
{"apiVersion": "abac.authorization.kubernetes.io/v1beta1", "kind": "Policy", "spec": {"group": "dev-users", "namespace": "*", "resource": "pods", "apiGroup": "*"}}
{"apiVersion": "abac.authorization.kubernetes.io/v1beta1", "kind": "Policy", "spec": {"user": "monitor", "namespace": "*", "resource": "*", "apiGroup": "*", "readonly": true}}
```

Enabled with `--authorization-mode=ABAC --authorization-policy-file=<file>`.

Why it's hard to manage:
- **Permissions are written per subject.** Five developers with the same access are five lines (or one group line). Adding "may create ConfigMaps" means finding and editing every matching line.
- **No verbs.** The only choice is `readonly: true` (get, list, watch) or everything. "Create Pods but not delete them" can't be expressed.
- **The file is read at startup.** Every change means editing a file on each control-plane node and restarting the API server.
- **Nothing to query.** Permissions aren't API objects, so no `kubectl get`, no audit of who has what.

### RBAC: roles, then bindings

RBAC splits the two questions ABAC mixes together:
1. **Role**: *what* is allowed (verbs on resources), defined once.
2. **RoleBinding**: *who* gets it (users, groups, ServiceAccounts).

![ABAC versus RBAC for the same four people. ABAC: one policy line per subject (dev-user, dev-user-2, group dev-users get pods in any namespace; security-1 gets certificatesigningrequests) in a JSON-lines file on the control-plane node; adding a permission means editing every matching line and restarting kube-apiserver, and only readonly true or false is possible. RBAC: Role developer (pods get list create delete, configmaps create) bound by one RoleBinding to dev-user, dev-user-2 and group dev-users; Role security (certificatesigningrequests get list create) bound to security-1. Adding a permission means editing one Role, adding a person means adding a subject to a binding, with no restart](./diagrams/09-abac-vs-rbac.svg)

**The difference in one line:** ABAC attaches permissions to each person; RBAC attaches permissions to a role and people to the role. Change the role once and everyone bound to it changes, live, through `kubectl`. The next chapter covers RBAC objects and commands.

### Webhook

The API server sends the request's attributes (user, groups, verb, resource) to an external service, which answers allow, deny, or no opinion. Configured with `--authorization-webhook-config-file` (a kubeconfig pointing at the service), or with the newer `--authorization-config` file, which can chain several webhooks.

## 3. The chain: `--authorization-mode`

```bash
grep authorization-mode /etc/kubernetes/manifests/kube-apiserver.yaml   # kubeadm: --authorization-mode=Node,RBAC
ps -ef | grep kube-apiserver | grep -o 'authorization-mode=[^ ]*'      # any setup
```

![The authorization chain for --authorization-mode=Node,RBAC,Webhook. An authenticated request (user, groups, verb, resource, namespace) goes to Node. Node allows it, or has no opinion and passes it to RBAC. RBAC allows it, or has no opinion and passes it to Webhook. Webhook allows, denies, or has no opinion. Any allow stops the chain and the request goes on to admission. An explicit deny, or no opinion at the end of the chain, gives 403 Forbidden](./diagrams/08-authorization-chain.svg)

Each authorizer gives one of three answers:

| Answer | Effect |
|---|---|
| **Allow** | Stop: the request goes on to admission |
| **Deny** | Stop: 403. Only Webhook and AlwaysDeny do this; Node and RBAC never deny |
| **No opinion** | Ask the next mode. If the last mode has no opinion either: 403 |

So when the course says a request "denied" by one mode is forwarded to the next, it means *not allowed by* that mode. **One allow is enough.** Because RBAC has no deny rules, you can't take a permission away with RBAC; you only stop granting it.

**Order matters at the edges:** `AlwaysAllow` anywhere in the list makes the cluster wide open, because RBAC can't override it with a deny.

**The `system:masters` group skips authorization entirely.** A certificate with `O=system:masters` (kubeadm's `super-admin.conf`) can't be restricted by RBAC or a webhook. Grant admin rights with a binding to the `cluster-admin` ClusterRole instead.

## 4. Corrections to the slides

| Slide | Correct |
|---|---|
| ABAC lines without `apiVersion` | Each line needs `"apiVersion": "abac.authorization.kubernetes.io/v1beta1"` |
| ABAC "can view / create / delete Pods" | ABAC has no per-verb control: a line grants everything unless `"readonly": true` |
| ABAC `"resource": "csr"` | Short names aren't matched: use `certificatesigningrequests` |
| A denied request is passed to the next mode | Only *no opinion* passes on. An explicit deny (Webhook) ends the chain |
| `--kubelet-client-certificate=.../apiserver-etcd-client.crt` | The API server uses a separate client certificate for kubelets (kubeadm: `apiserver-kubelet-client.crt`) |

---

## Exam angle

- **Read the 403.** It names user, verb, resource, API group and namespace: that's the rule you need to add.
- **Test as someone else:** `k auth can-i delete nodes --as developer`, `k auth can-i list pods --as jane --as-group dev-users -n dev`, `k auth can-i --list --as system:serviceaccount:dev:bot -n dev`.
- **Which modes are on?** `grep authorization-mode /etc/kubernetes/manifests/kube-apiserver.yaml`. If a task has you change it, edit the manifest (not the running Pod), then wait for the API server to come back: `watch crictl ps` on the node.
- **A user that should be in a group isn't:** check the certificate's `O=` with `openssl x509 -in jane.crt -noout -subject`, or `k auth whoami` with that user's kubeconfig.
- **Trap:** adding `AlwaysAllow` or removing `RBAC` to "fix" access breaks the cluster's security and isn't what the task wants. Grant access with RBAC.

## References

- [Authorization](https://kubernetes.io/docs/reference/access-authn-authz/authorization/) — "Authorization modes", the allow / deny / no-opinion chain, "The system:masters group"
- [Using Node Authorization](https://kubernetes.io/docs/reference/access-authn-authz/node/) — what kubelets may read and write
- [Using ABAC Authorization](https://kubernetes.io/docs/reference/access-authn-authz/abac/) — "Policy File Format" and examples
- [Webhook Mode](https://kubernetes.io/docs/reference/access-authn-authz/webhook/) — the `SubjectAccessReview` request and response

## Related notes

- CKAD: [Authorization](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/05-authorization.md) — the developer's view
