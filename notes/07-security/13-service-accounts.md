# 13 — ServiceAccounts

Kubernetes has two kinds of identity. **Users** are people (admins, developers); Kubernetes stores nothing about them and trusts a certificate or token ([02](02-authentication.md)). **ServiceAccounts** are for programs: an app in a Pod that calls the API, a CI/CD pipeline, a monitoring tool. They are real, namespaced API objects.

The ServiceAccount is the **ID card**; a **token** is what the program shows to prove it holds the card. The API server checks the token, then RBAC decides what that ServiceAccount may do ([11](11-rbac.md)).

![Inside the cluster: a Pod sets spec.serviceAccountName (omitted means default); the kubelet requests a token bound to that Pod, refreshes it before it expires, and mounts it in the projected volume kube-api-access-xxxxx at /var/run/secrets/kubernetes.io/serviceaccount with files token, ca.crt and namespace. Outside the cluster: kubectl create token dashboard-sa --duration 2h prints a token that is stored nowhere, pasted into a CI/CD, monitoring or dashboard tool as Authorization: Bearer. Both reach kube-apiserver, which sees user system:serviceaccount:default:dashboard-sa with groups system:serviceaccounts and system:serviceaccounts:default, then RBAC authorizes it through a binding with subject kind ServiceAccount; the default ServiceAccount has no permissions](./diagrams/12-serviceaccount-token.svg)

---

## 1. The identity a ServiceAccount gets

| | Value for ServiceAccount `dashboard-sa` in namespace `default` |
|---|---|
| Username | `system:serviceaccount:default:dashboard-sa` |
| Groups | `system:serviceaccounts`, `system:serviceaccounts:default` |
| RBAC subject | `kind: ServiceAccount`, `name: dashboard-sa`, `namespace: default` |
| `kubectl` flag | `--serviceaccount=default:dashboard-sa` |

## 2. The `default` ServiceAccount

- **Every namespace has one**, named `default`. Delete it and the control plane recreates it.
- **A Pod that doesn't name a ServiceAccount gets `default`.** The ServiceAccount admission controller fills in `spec.serviceAccountName: default` when the Pod is created. This holds for Pods made by Deployments, StatefulSets, Jobs and so on: their Pod template is just a Pod spec.
- **`default` has no permissions** beyond the API discovery every authenticated identity gets. Give an app its own ServiceAccount and bind only what it needs, rather than binding roles to `default` (every Pod in the namespace would get them).

## 3. Create one and use it

```bash
k create serviceaccount dashboard-sa -n default          # short: k create sa
k get sa -n default
```

**In a Pod** (no `kubectl run` flag for it: generate, then add the line):

```yaml
spec:
  serviceAccountName: dashboard-sa     # Pod spec level, next to containers
  containers:
  - name: dashboard
    image: my-dashboard
```

**In a Deployment**, it goes in `spec.template.spec`. The fastest way on an existing Deployment:

```bash
k set serviceaccount deploy/web dashboard-sa -n default   # edits the template: rolls out new Pods
```

**`serviceAccountName` can't be changed on a running Pod.** Delete and recreate it (`k replace --force -f pod.yaml`). A Deployment handles that for you with a rollout.

**Give it permissions:**

```bash
k create role pod-reader -n default --verb=get,list,watch --resource=pods
k create rolebinding dashboard-sa-pod-reader -n default --role=pod-reader --serviceaccount=default:dashboard-sa
k auth can-i list pods -n default --as system:serviceaccount:default:dashboard-sa
```

## 4. Tokens inside a Pod

The kubelet requests a token from the API server (the TokenRequest API) and mounts it in a **projected volume**: a directory the kubelet builds from several sources and keeps up to date. You see it in `k describe pod` as `kube-api-access-<random>`.

| File in `/var/run/secrets/kubernetes.io/serviceaccount/` | Source |
|---|---|
| `token` | A signed JWT for the Pod's ServiceAccount |
| `ca.crt` | The cluster CA, from ConfigMap `kube-root-ca.crt`, to verify the API server |
| `namespace` | The Pod's namespace, through the Downward API |

The token is **bound to the Pod**: it expires after about an hour (`expirationSeconds: 3607`), the kubelet replaces it once it's 80% through its lifetime, and it stops working when the Pod is deleted. Apps must re-read the file, not cache it.

From inside the Pod, this is how an app calls the API:

```bash
SA=/var/run/secrets/kubernetes.io/serviceaccount
curl --cacert $SA/ca.crt -H "Authorization: Bearer $(cat $SA/token)" \
  https://kubernetes.default.svc/api/v1/namespaces/$(cat $SA/namespace)/pods
```

**Turn the mount off** for apps that never call the API (less to steal if the Pod is compromised):

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: dashboard-sa
automountServiceAccountToken: false    # for every Pod using this SA
---
apiVersion: v1
kind: Pod
spec:
  serviceAccountName: dashboard-sa
  automountServiceAccountToken: false  # this Pod only; wins over the SA setting
```

## 5. Tokens for something outside the cluster

```bash
k create token dashboard-sa -n default                  # valid 1 h by default
k create token dashboard-sa -n default --duration 2h    # ask for longer (the server may cap it)
```

The token is printed, not stored: no Secret, no object. Copy it into the tool. It's a JWT whose `sub` claim is `system:serviceaccount:default:dashboard-sa`. Test it:

```bash
TOKEN=$(k create token dashboard-sa)
curl -k https://<cp-ip>:6443/api/v1/namespaces/default/pods -H "Authorization: Bearer $TOKEN"
# 403 ... User "system:serviceaccount:default:dashboard-sa" cannot list ...  = token works, RBAC missing
```

**Long-lived token (only when a tool can't renew):** a Secret of type `kubernetes.io/service-account-token` with an annotation naming the ServiceAccount; the control plane fills in the token. It never expires until the Secret is deleted.

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: dashboard-sa-token
  annotations:
    kubernetes.io/service-account.name: dashboard-sa
type: kubernetes.io/service-account-token
```

```bash
k get secret dashboard-sa-token -o jsonpath='{.data.token}' | base64 -d
```

Before 1.24 Kubernetes created one of these for every ServiceAccount automatically. It no longer does: `k get sa` shows `SECRETS 0`.

## 6. Corrections to the slides

| Slide | Correct |
|---|---|
| `k get serviceaccount` shows `default` with `SECRETS 1` | A cluster on 1.24+ shows `0`: token Secrets aren't auto-created any more |
| `describe serviceaccount dashboard-sa` prints `Name: default` | It prints `Name: dashboard-sa` |
| `curl ... -insecure` | Two hyphens: `--insecure` (or `-k`) |
| ServiceAccount file named `service-definition.yml` | It's a ServiceAccount, not a Service |
| `kubectl exec -it pod ls /var/run/...` | Current kubectl needs `--` before the command: `k exec pod -- ls /var/run/secrets/kubernetes.io/serviceaccount` |

---

## Exam angle

- **"Create ServiceAccount X and use it in Deployment Y":** `k create sa X -n ns`, then `k set serviceaccount deploy/Y X -n ns`. Verify with `k get pod <new pod> -o jsonpath='{.spec.serviceAccountName}'`.
- **"Give ServiceAccount X permission to ...":** Role + RoleBinding with `--serviceaccount=ns:X` (namespace **and** name, colon). Check with `k auth can-i ... --as system:serviceaccount:ns:X`.
- **"Generate a token for X and save it to a file":** `k create token X -n ns > /path/token`.
- **Pod gets `403 ... User "system:serviceaccount:ns:default" cannot ...`:** the Pod runs as `default`. Set the right ServiceAccount, or bind the missing permission to the one it uses.
- **Trap:** binding a ServiceAccount from the wrong namespace. `--serviceaccount=default:X` in a RoleBinding in `dev` grants `default`'s X access to `dev`, not `dev`'s X.

## References

- [Configure Service Accounts for Pods](https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/) — "Opt out of API credential automounting", "Use more than one ServiceAccount", "Manually create an API token", long-lived token Secret
- [Service Accounts](https://kubernetes.io/docs/concepts/security/service-accounts/) — default ServiceAccounts, use cases, authenticating credentials
- [Managing Service Accounts](https://kubernetes.io/docs/reference/access-authn-authz/service-accounts-admin/) — the projected `kube-api-access` volume, bound tokens, the ServiceAccount admission controller

## Related notes

- CKAD: [Service accounts](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/02-configuration/09-service-accounts.md) — the developer's view
