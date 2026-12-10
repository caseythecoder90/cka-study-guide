# 12 — ClusterRoles and ClusterRoleBindings

A Role and RoleBinding ([11](11-rbac.md)) live in a namespace and grant only there. That can't cover **nodes**, **PersistentVolumes** or **namespaces** themselves, because those objects aren't in any namespace. For them you need a **ClusterRole** and a **ClusterRoleBinding**: the same rules and subjects, but the objects themselves are cluster-scoped.

---

## 1. Namespaced vs cluster-scoped resources

Every resource type is one or the other, never both.

| Namespaced (exist inside a namespace) | Cluster-scoped (no namespace) |
|---|---|
| pods, deployments, replicasets, statefulsets, daemonsets, jobs, cronjobs | nodes |
| services, endpoints, ingresses, networkpolicies | persistentvolumes |
| configmaps, secrets, serviceaccounts | storageclasses |
| persistentvolumeclaims | namespaces |
| roles, rolebindings | clusterroles, clusterrolebindings |
| resourcequotas, limitranges, events, leases | certificatesigningrequests, priorityclasses, ingressclasses, CRDs |

```bash
k api-resources --namespaced=true      # namespaced
k api-resources --namespaced=false     # cluster-scoped
k api-resources | grep -i <kind>       # NAMESPACED column true/false
```

Note the pairs that split across the line: a **PVC** is namespaced, the **PV** it binds is not; a **Role** is namespaced, a **ClusterRole** is not.

A cluster-scoped object ignores `-n`: `k get nodes -n dev` lists every node.

## 2. Four combinations

![Role plus RoleBinding: namespaced resources in one namespace, both objects in that namespace. ClusterRole plus RoleBinding: namespaced resources in the binding's namespace only, used to reuse one role such as view, edit or admin per namespace. ClusterRole plus ClusterRoleBinding: cluster-scoped resources such as nodes, PVs and namespaces, plus namespaced resources in all namespaces, plus non-resource URLs such as /healthz and /metrics. Role plus ClusterRoleBinding: not possible, a ClusterRoleBinding's roleRef must be a ClusterRole](./diagrams/11-binding-combinations.svg)

**The binding decides where the permission applies, not the role.** A ClusterRole is a reusable definition; bound with a RoleBinding it grants only in that RoleBinding's namespace. Bound with a ClusterRoleBinding it grants everywhere.

| You want | Use |
|---|---|
| Pods in namespace `dev` | Role + RoleBinding (or ClusterRole + RoleBinding in `dev`) |
| The same "developer" rights in 10 namespaces | One ClusterRole, 10 RoleBindings |
| Pods in **every** namespace | ClusterRole + ClusterRoleBinding |
| Nodes, PVs, StorageClasses, namespaces, CSRs | ClusterRole + ClusterRoleBinding: nothing else works |

## 3. Create them imperatively

```bash
k create clusterrole node-admin --verb=get,list,watch,create,delete --resource=nodes
k create clusterrolebinding michelle-node-admin --clusterrole=node-admin --user=michelle

k create clusterrole storage-admin --verb=get,list,watch,create,delete \
  --resource=persistentvolumes,storageclasses.storage.k8s.io
k create clusterrolebinding michelle-storage-admin --clusterrole=storage-admin --user=michelle

k create rolebinding dev-view -n dev --clusterrole=view --group=dev-users   # ClusterRole, one namespace
k create clusterrole healthz --verb=get --non-resource-url=/healthz --non-resource-url=/livez
```

Same flags as `create role` / `create rolebinding` ([11](11-rbac.md#1-create-them-imperatively)), plus `--non-resource-url`. No `-n`: both objects are cluster-scoped. A ServiceAccount subject still needs its namespace: `--serviceaccount=dev:bot`.

## 4. The YAML

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: node-admin                 # no namespace
rules:
- apiGroups: [""]
  resources: ["nodes"]
  verbs: ["get", "list", "watch", "create", "delete"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: michelle-node-admin        # no namespace
subjects:
- kind: User
  name: michelle
  apiGroup: rbac.authorization.k8s.io
roleRef:
  kind: ClusterRole                # must be ClusterRole
  name: node-admin
  apiGroup: rbac.authorization.k8s.io
```

A RoleBinding that uses a ClusterRole changes only `roleRef.kind: ClusterRole`; it keeps its `metadata.namespace`.

## 5. Built-in ClusterRoles

```bash
k get clusterroles                                  # dozens; most start with system:
k get clusterroles | grep -v '^system:'             # the user-facing ones
k describe clusterrole view
```

| ClusterRole | Grants | Usually bound with |
|---|---|---|
| `cluster-admin` | Everything, everywhere | ClusterRoleBinding (admins only) |
| `admin` | Read/write most objects in a namespace, **including Roles and RoleBindings**. Not ResourceQuotas or the Namespace itself | RoleBinding |
| `edit` | Read/write most objects, including Secrets. **No** Roles or RoleBindings | RoleBinding |
| `view` | Read most objects. **No Secrets**, no Roles or RoleBindings | RoleBinding |
| `system:*` | Control-plane components, kubelets, controllers | Created by Kubernetes; don't edit |

`k create rolebinding ... --clusterrole=edit` is usually faster than writing your own Role when a task allows it.

**Who is cluster admin on a kubeadm cluster?**

```bash
k get clusterrolebindings -o wide | grep cluster-admin
# cluster-admin            ClusterRole/cluster-admin  ... system:masters
# kubeadm:cluster-admins   ClusterRole/cluster-admin  ... kubeadm:cluster-admins   (the group in admin.conf's certificate)
```

## 6. Inspect and check

```bash
k get clusterroles,clusterrolebindings
k get clusterrolebindings -o wide | grep michelle       # ROLE, USERS, GROUPS, SERVICEACCOUNTS
k describe clusterrole node-admin
k describe clusterrolebinding michelle-node-admin
k get clusterroles --no-headers | wc -l                 # count
k auth can-i list nodes --as michelle                   # cluster-scoped: no -n
k auth can-i list pods -A --as michelle                 # all namespaces
k auth can-i list pods -n dev --as x --as-group dev-users   # --as-group needs --as
```

## 7. Corrections to the slides

| Slide | Correct |
|---|---|
| Storage Admin "can delete PVCs" | PVCs are namespaced. A ClusterRoleBinding grants it in every namespace; a RoleBinding to the same ClusterRole grants it in one |
| ClusterRoleBinding subject `name: cluster-admin`, while the picture shows dev-user | The subject is the user who gets the rights (`dev-user`). `cluster-admin` is the name of a built-in ClusterRole: avoid reusing it for a user |
| "Can create Nodes" | Nodes normally register themselves through their kubelet; people mostly need `get`, `list`, `delete`, `patch` (cordon, labels) |

---

## Exam angle

- **"Allow user X to manage nodes / PVs / StorageClasses":** ClusterRole + ClusterRoleBinding, two imperative commands, then `k auth can-i list nodes --as X`. StorageClasses are in `storage.k8s.io`; `--resource=storageclasses` fills that in.
- **"Grant read-only access to namespace Y":** `k create rolebinding ... -n Y --clusterrole=view --user=X`. Check `-n Y` gives yes and another namespace gives no.
- **"How many ClusterRoles / which subjects have cluster-admin?":** `k get clusterroles --no-headers | wc -l`, `k get clusterrolebindings -o wide | grep cluster-admin`.
- **"What namespace is this ClusterRole in?"** None: it's cluster-scoped. Same for ClusterRoleBindings, nodes, PVs.
- **Trap:** binding a ClusterRole with a ClusterRoleBinding when the task said "in namespace Y". That grants every namespace and fails the check.

## References

- [Using RBAC Authorization](https://kubernetes.io/docs/reference/access-authn-authz/rbac/) — "Role and ClusterRole", "RoleBinding and ClusterRoleBinding", "ClusterRole example", "User-facing roles"
- [kubectl create clusterrole](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/kubectl_create_clusterrole/) and [kubectl create clusterrolebinding](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/kubectl_create_clusterrolebinding/) — flags, `--non-resource-url`, examples

## Related notes

- CKAD: [Cluster roles](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/07-cluster-roles.md) — the developer's view
