# 11 — Role-Based Access Control (RBAC)

RBAC is the authorization mode every exam cluster runs (`--authorization-mode=Node,RBAC`, [10](10-authorization.md)). It uses two kinds of object:

- **Role**: *what* is allowed. A list of rules (API groups + resources + verbs) inside one **namespace**.
- **RoleBinding**: *who* gets it. Points at one Role (`roleRef`) and lists **subjects** (users, groups, ServiceAccounts), in the same namespace.

A Role does nothing until something binds it. RBAC only adds permissions: there are no deny rules ([10](10-authorization.md#3-the-chain---authorization-mode)).

ClusterRoles and ClusterRoleBindings, for cluster-scoped resources like nodes, are the next chapter.

![Subjects (User dev-user from a certificate CN or token, Group dev-users from a certificate O or token groups, ServiceAccount dev:bot) are listed in RoleBinding devuser-developer-binding in namespace dev. The binding's roleRef, which can't be changed, points to Role developer in the same namespace: pods get, list, watch, create, update, delete; configmaps create. Both objects grant only inside namespace dev](./diagrams/10-rbac-objects.svg)

---

## 1. Create them imperatively

```bash
k create role developer -n dev --verb=get,list,watch,create,update,delete --resource=pods
k create rolebinding devuser-developer-binding -n dev --role=developer --user=dev-user
```

| Flag | Fills in |
|---|---|
| `--verb=get,list` | `verbs` (comma list, or repeat the flag) |
| `--resource=pods,deployments.apps` | `resources` and `apiGroups`: kubectl looks the group up for you. Singular or short names work (`deploy`) |
| `--resource=pods/log` | A subresource |
| `--resource-name=blue --resource-name=orange` | `resourceNames` |
| `--user=dev-user` · `--group=dev-users` · `--serviceaccount=dev:bot` | `subjects` (repeat for several) |
| `--role=developer` | `roleRef` |

One `create role` gives every resource the **same** verbs. For different verbs per resource (the Developer role on the slides: full access to Pods, only `create` on ConfigMaps), generate and edit:

```bash
k create role developer -n dev --verb=get,list,watch,create,update,delete --resource=pods $do > role.yaml
vim role.yaml          # add the configmaps rule
k apply -f role.yaml
```

## 2. The YAML

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: developer
  namespace: dev                     # omitted = your current namespace
rules:
- apiGroups: [""]                    # core group; Deployments would be ["apps"]
  resources: ["pods"]                # lowercase plural, as in the URL
  verbs: ["get", "list", "watch", "create", "update", "delete"]
- apiGroups: [""]
  resources: ["configmaps"]
  verbs: ["create"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: devuser-developer-binding
  namespace: dev
subjects:
- kind: User
  name: dev-user                     # matched exactly, case-sensitive
  apiGroup: rbac.authorization.k8s.io
- kind: Group
  name: dev-users
  apiGroup: rbac.authorization.k8s.io
- kind: ServiceAccount               # no apiGroup; needs its namespace
  name: bot
  namespace: dev
roleRef:
  kind: Role
  name: developer
  apiGroup: rbac.authorization.k8s.io
```

Field reference without the docs: `k explain role.rules`, `k explain rolebinding.subjects`.

**Rules add up.** A request is allowed if **any** rule in **any** Role bound to the user (or to one of their groups) matches. A rule matches when the API group, resource and verb all match.

| Field | Values |
|---|---|
| `apiGroups` | `""` core, `apps`, `batch`, `networking.k8s.io`, ... (`k api-resources`, [09](09-api-groups.md)). `"*"` = all |
| `resources` | Lowercase plural: `pods`, `configmaps`, `deployments`. Subresources: `pods/log`, `pods/exec`, `deployments/scale`. `"*"` = all |
| `verbs` | `get`, `list`, `watch`, `create`, `update`, `patch`, `delete`, `deletecollection`. `"*"` = all |
| `resourceNames` | Limit to named objects (below). Empty = all |

**What kubectl needs:** `k get pods` = `list`, `k get pod x` = `get`, `-w` = `watch`, `k apply` = `get` + `create` or `patch`, `k edit` = `get` + `patch`, `k logs` = `get` on `pods/log`, `k exec` = `create` on `pods/exec`.

## 3. resourceNames: limit to specific objects

```yaml
rules:
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get", "update", "delete"]
  resourceNames: ["blue", "orange"]  # only these two Pods
```

Works for `get`, `update`, `patch`, `delete`. It **doesn't** work for:
- **`create`**: the object has no name yet when authorization runs. Put `create` in a separate rule without `resourceNames`.
- **`list` / `watch`**: only if the client asks for the name too: `k get pods --field-selector=metadata.name=blue`. A plain `k get pods` is refused.

## 4. Inspect

```bash
k get roles,rolebindings -n dev
k get rolebindings -A -o wide                   # ROLE, USERS, GROUPS, SERVICEACCOUNTS columns
k get rolebindings -A -o wide | grep dev-user   # every binding that names a user
k describe role developer -n dev                # Resources, Resource Names, Verbs per rule
k describe rolebinding devuser-developer-binding -n dev   # Role + Subjects
k get roles -A --no-headers | wc -l             # count
```

## 5. Check access

```bash
k auth can-i create pods -n dev                           # as yourself
k auth can-i create pods -n dev --as dev-user             # as another user
k auth can-i create pods -n test --as dev-user            # no: the Role is only in dev
k auth can-i list deployments.apps -n dev --as dev-user   # resource.group
k auth can-i get pods/log -n dev --as dev-user            # subresource
k auth can-i get pods -n dev --as dev-user --as-group dev-users
k auth can-i --list -n dev --as dev-user                  # everything this user may do in dev
k get pods -n dev --as dev-user                           # run the real command as them
```

`--as` needs the `impersonate` permission, which the admin kubeconfig has. Always check the namespace: without `-n`, `can-i` checks your current one.

## 6. Change

| Change | How |
|---|---|
| Add a verb or rule | `k edit role developer -n dev`. Takes effect immediately for everyone bound |
| Add a subject | `k edit rolebinding ...` and append to `subjects`, or create a second binding |
| Point a binding at another Role | **Not possible**: `roleRef` is immutable. Delete and recreate the binding (`k create ... $do > b.yaml`, edit, `k replace --force -f b.yaml`) |
| Remove access | Delete the binding, or the rule from the Role |

## 7. Corrections to the slides

| Slide | Correct |
|---|---|
| `resources: ["ConfigMap"]` | `configmaps`: lowercase plural. `ConfigMap` matches nothing, so the rule silently grants nothing. `k create role` normalizes the name for you |
| `resourceNames: ["blue", "orange"]` with `create` in `verbs` | `create` can't be limited by name: that rule never allows creating `blue` or `orange` |
| `describe role` shows `watch` that the YAML didn't have | Without `watch`, `k get pods -w` is refused. Add it when the role should read Pods |
| Role and RoleBinding without `namespace:` | They land in your current namespace. Set `-n` or `metadata.namespace` |

---

## Exam angle

- **Typical task:** "Create a Role `X` in namespace `Y` allowing user `Z` to get, list and create Pods." Two imperative commands with `-n Y`, then `k auth can-i create pods -n Y --as Z` (yes) and the same in another namespace (no).
- **Different verbs per resource:** generate with `$do`, add the second rule, apply. Don't write the YAML from scratch.
- **"Which user/ServiceAccount can do X?":** `k get rolebindings -A -o wide`, then `k describe role` on the candidates.
- **Fix access that doesn't work:** check in order: binding namespace, `roleRef` name, subject name and kind (User vs ServiceAccount, its namespace), the rule's `apiGroups`, then `resources` spelling.
- **Trap:** the wrong namespace. Role, RoleBinding and the `can-i` check all need the same `-n`.

## References

- [Using RBAC Authorization](https://kubernetes.io/docs/reference/access-authn-authz/rbac/) — "Role example", "RoleBinding examples", "Referring to resources" (subresources, `resourceNames`), "Referring to subjects", "Command-line utilities"
- [kubectl create role](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/kubectl_create_role/) and [kubectl create rolebinding](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/kubectl_create_rolebinding/) — flags and examples
- [kubectl auth can-i](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_auth/kubectl_auth_can-i/) — `--as`, `--list`, subresources

## Related notes

- CKAD: [RBAC](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/06-rbac.md) — the developer's view
