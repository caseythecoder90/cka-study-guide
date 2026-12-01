# 02 — Authentication

Authentication answers **"who is making this request?"** It's the first check the API server runs on every request, whether it comes from `kubectl`, `curl` or a controller ([01](01-kubernetes-security-primitives.md)).

---

## 1. Who needs access

| Who | Identity in Kubernetes | Managed by |
|---|---|---|
| Admins, developers | **User**: just a name (and groups) | Outside the cluster: certificates, a token file, an identity provider |
| Processes, CI jobs, controllers ("bots") | **ServiceAccount** | Kubernetes: a real API object in a namespace |
| End users of your applications | Not a Kubernetes concern | The application itself |

There is no User object, so this doesn't exist:

```bash
k create user jane      # no such command
k get users             # error: the server doesn't have a resource type "users"
k create serviceaccount builder    # works: ServiceAccounts are objects
k get serviceaccounts
```

## 2. How the API server authenticates

The API server can have several authenticators enabled at once. It tries them in turn, and the first that recognizes the credential sets the user name, UID and groups.

| Method | Credential | Chapter |
|---|---|---|
| X.509 client certificates | A certificate signed by the cluster CA | TLS chapters (next) |
| Bearer tokens: static token file, ServiceAccount tokens, OIDC, webhook | `Authorization: Bearer <token>` header | Below; ServiceAccounts later |
| Identity services (LDAP, Active Directory, ...) | Through OIDC or a webhook, never directly | Not on the exam |

A request with **no** credential isn't rejected outright: it becomes the user `system:anonymous`. Authorization then refuses it, so you get **403**, not 401. A **wrong** credential gets 401.

## 3. Static token file

The simplest method, and the one the lecture demonstrates. A CSV file with one user per line: `token,user,uid`, then optional groups (quote several, as in the second line):

```csv
KpjCVbI7rCFAHYPkByTIzRb7gu1cUc4B,user10,u0010,group1
rJjncHmvtXHc6MlWQddhtvNyyhgTdxSC,user11,u0011,"group1,group2"
```

Point the API server at it with `--token-auth-file`. On kubeadm the API server is a static Pod, so the file must also be **mounted** into it:

```yaml
# /etc/kubernetes/manifests/kube-apiserver.yaml
spec:
  containers:
  - command:
    - kube-apiserver
    - --token-auth-file=/etc/kubernetes/auth/user-tokens.csv
    volumeMounts:
    - name: user-auth
      mountPath: /etc/kubernetes/auth
      readOnly: true
  volumes:
  - name: user-auth
    hostPath:
      path: /etc/kubernetes/auth
      type: Directory
```

The kubelet restarts the API server when the manifest changes. Then call the API with the token:

```bash
curl -k https://<control-plane-ip>:6443/api/v1/namespaces/default/pods \
  -H "Authorization: Bearer KpjCVbI7rCFAHYPkByTIzRb7gu1cUc4B"
# 403 Forbidden: authenticated as user10, but RBAC grants nothing yet

k create role pod-reader --verb=get,list --resource=pods
k create rolebinding user10-pod-reader --role=pod-reader --user=user10
# same curl: 200 and a PodList
```

Or give the token to `kubectl` instead of `curl`:

```bash
k config set-credentials user10 --token=KpjCVbI7rCFAHYPkByTIzRb7gu1cUc4B
k get pods --user=user10
```

**Why it's not for production:** the tokens are plain text on the control plane node, they never expire, and adding or removing a user needs an API server restart.

**Not anymore:** older versions of this lecture also show a **static password file** (`--basic-auth-file`, `password,user,uid`, used with `curl -u user:password`). That was **removed in 1.19**; the flag no longer exists.

---

## Exam angle

- Users aren't created with `kubectl`. On the exam a "new user" is made with a **client certificate** and a CSR, then given access with RBAC (next chapters).
- **Diagnosing access:** 401 = the credential is wrong or expired (authentication); 403 = the user is known but not allowed (authorization, fix with RBAC).
- **Editing the API server manifest:** a new file flag also needs a `volumeMount` and a `hostPath` volume, or the API server crashes. If it doesn't come back, check `crictl ps -a | grep kube-apiserver` and `crictl logs <id>`.
- `k auth can-i list pods --as user10` checks a user's permissions without their token.

## References

- [Authenticating](https://kubernetes.io/docs/reference/access-authn-authz/authentication/) — "Users in Kubernetes", "Authentication strategies", "Static token file" (the CSV format), "Anonymous requests"
- [kube-apiserver](https://kubernetes.io/docs/reference/command-line-tools-reference/kube-apiserver/) — `--token-auth-file`, `--anonymous-auth`

## Related notes

- CKAD: [Authentication](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/02-authentication.md) — the developer's view
