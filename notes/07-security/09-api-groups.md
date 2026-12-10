# 09 — API Groups

Everything in Kubernetes is an HTTP request to the kube-apiserver: `kubectl`, the scheduler, the kubelet and controllers all call the same REST API on port `6443`. The API is a tree of URL paths. Knowing that tree matters for one exam reason above all: **an RBAC rule names resources by their API group**. The next chapters (authorization, RBAC) assume you can look up which group a resource belongs to.

```bash
k get pods -v=6          # prints: GET https://<cp>:6443/api/v1/namespaces/default/pods
k get deploy -v=6        # prints: GET https://<cp>:6443/apis/apps/v1/namespaces/default/deployments
```

---

## 1. The top-level paths

![Paths served by the API server. Core group: /api/v1 holding pods, services, nodes, namespaces, configmaps, secrets, serviceaccounts, persistentvolumes, persistentvolumeclaims, events, endpoints and replicationcontrollers; in YAML apiVersion v1, in RBAC the empty-string group. Named groups at /apis/group/version/resource: apps/v1 (deployments, replicasets, statefulsets, daemonsets), networking.k8s.io/v1 (networkpolicies, ingresses, ingressclasses), rbac.authorization.k8s.io/v1 (roles, rolebindings, clusterroles, clusterrolebindings), certificates.k8s.io/v1 (certificatesigningrequests), and more such as storage.k8s.io, batch, autoscaling, policy and CRD groups. Each resource has verbs: get, list, watch, create, update, patch, delete, deletecollection. Paths that are not resources: /version, /livez /readyz /healthz, /metrics, /openapi/v2 and v3, /logs](./diagrams/06-api-groups-tree.svg)

| Path | What it serves | Who may read it by default |
|---|---|---|
| `/api` | The **core** group (only version: `v1`) | Authenticated users (discovery) |
| `/apis` | Every **named** group, including CRDs and aggregated APIs such as `metrics.k8s.io` | Authenticated users (discovery) |
| `/version` | The server's version (`gitVersion`, `goVersion`, `platform`) | **Everyone, even anonymous** |
| `/livez`, `/readyz` | Health: is the process alive, is it ready to serve. `?verbose` lists each check | Everyone, even anonymous |
| `/healthz` | Old health endpoint, **deprecated since 1.16**; use `/livez` and `/readyz` | Everyone, even anonymous |
| `/metrics` | Prometheus-format metrics of the API server itself | Needs RBAC on the non-resource URL `/metrics` |
| `/openapi/v2`, `/openapi/v3` | The schema of every resource. `kubectl explain` reads it | Authenticated users |
| `/logs` | Log files from `/var/log` on the control-plane node, behind `--enable-logs-handler` (off by default in recent releases) | Admins |

The "everyone" rows come from the default ClusterRole `system:public-info-viewer`, bound to both `system:authenticated` and `system:unauthenticated`. That's why `/version` answers a `curl` with no credentials and `/` does not.

**Paths that aren't resources** (`/version`, `/livez`, `/metrics`, `/logs`) have no group. RBAC grants them with `nonResourceURLs` in a ClusterRole, not with `apiGroups`/`resources`.

## 2. Core group vs named groups

**Core group** (also called the legacy group): the original API, served at `/api/v1`. The group name is the **empty string**.

**Named groups**: everything added later, at `/apis/<group>/<version>`. Each group gets its own version track, so `apps/v1` can be stable while another group is still `v1beta1`. CRDs add their own named groups the same way.

The same group name appears in three places with three spellings:

| Where | Core group (Pod) | Named group (Deployment) |
|---|---|---|
| URL | `/api/v1/namespaces/default/pods` | `/apis/apps/v1/namespaces/default/deployments` |
| Manifest `apiVersion:` | `v1` | `apps/v1` |
| RBAC rule `apiGroups:` | `[""]` | `["apps"]` |
| `kubectl api-resources` APIVERSION column | `v1` | `apps/v1` |

**Rule:** in `apiVersion`, whatever is before the `/` is the group; no `/` means the core group.

**The full URL of an object:**

```
/api/v1/namespaces/<ns>/<resource>/<name>                   core, namespaced
/api/v1/<resource>/<name>                                   core, cluster-scoped (nodes, persistentvolumes, namespaces)
/apis/<group>/<version>/namespaces/<ns>/<resource>/<name>   named, namespaced
/apis/<group>/<version>/<resource>/<name>                   named, cluster-scoped (clusterroles, storageclasses, csr)
/api/v1/namespaces/<ns>/pods/<name>/log                     a subresource: pods/log, pods/exec, deployments/scale
```

### Groups you'll meet in the CKA

| Group | Resources |
|---|---|
| `""` (core) | pods, services, endpoints, nodes, namespaces, configmaps, secrets, serviceaccounts, persistentvolumes, persistentvolumeclaims, events, replicationcontrollers, resourcequotas, limitranges, bindings |
| `apps` | deployments, replicasets, statefulsets, daemonsets, controllerrevisions |
| `batch` | jobs, cronjobs |
| `autoscaling` | horizontalpodautoscalers |
| `policy` | poddisruptionbudgets |
| `networking.k8s.io` | networkpolicies, ingresses, ingressclasses |
| `gateway.networking.k8s.io` | gateways, httproutes, gatewayclasses (CRDs, installed separately) |
| `storage.k8s.io` | storageclasses, csidrivers, csinodes, volumeattachments |
| `rbac.authorization.k8s.io` | roles, rolebindings, clusterroles, clusterrolebindings |
| `authentication.k8s.io` | tokenreviews, selfsubjectreviews (`kubectl auth whoami`) |
| `authorization.k8s.io` | subjectaccessreviews, selfsubjectaccessreviews (`kubectl auth can-i`) |
| `certificates.k8s.io` | certificatesigningrequests ([07](07-certificates-api.md)) |
| `coordination.k8s.io` | leases (leader election, node heartbeats) |
| `apiextensions.k8s.io` | customresourcedefinitions |
| `admissionregistration.k8s.io` | validatingwebhookconfigurations, mutatingwebhookconfigurations |

Don't memorize this: `k api-resources` prints it for the cluster in front of you.

## 3. Resources and verbs

Inside a group/version are **resources** (always lowercase plural in the URL: `deployments`), and on each resource you perform **verbs**. The verb is what an RBAC rule grants. The API server derives it from the HTTP method and whether the path names one object or a collection:

| HTTP method | Verb | Example |
|---|---|---|
| `GET` one object | `get` | `k get pod web` |
| `GET` a collection | `list` | `k get pods` |
| `GET ...?watch=true` | `watch` | `k get pods -w` |
| `POST` | `create` | `k create`, `k apply` (new object) |
| `PUT` | `update` | `k replace`, `k edit` |
| `PATCH` | `patch` | `k apply` (existing object), `k label`, `k scale` |
| `DELETE` one object | `delete` | `k delete pod web` |
| `DELETE` a collection | `deletecollection` | `DELETE /api/v1/namespaces/<ns>/pods` (`k delete pods --all` sends one delete per Pod instead) |

`get`, `list` and `watch` all return the full object: granting `list` on `secrets` reveals their data just as `get` does.

`k api-resources -o wide` shows the verbs each resource supports.

## 4. Reaching the API without kubectl

![Three ways to reach kube-apiserver on 6443. curl with --cert, --key and --cacert talks HTTPS directly. kubectl get --raw /apis talks HTTPS directly using the kubeconfig, with no extra process. curl http://localhost:8001 talks plain HTTP to kubectl proxy, which listens on 127.0.0.1:8001 and adds the kubeconfig credentials before forwarding over HTTPS. kube-proxy is unrelated: a DaemonSet on every node that writes iptables or IPVS rules for Services](./diagrams/07-api-access-paths.svg)

**No credentials:** you're `system:anonymous`, and only the public paths answer.

```bash
curl -k https://localhost:6443/version       # works
curl -k https://localhost:6443/              # 403: User "system:anonymous" cannot get path "/"
```

**With a client certificate** (on a kubeadm control plane, as in [05](05-generating-certificates.md)):

```bash
curl https://localhost:6443/apis \
  --cacert /etc/kubernetes/pki/ca.crt --cert admin.crt --key admin.key
```

Use `--cacert` **or** `-k`, not both: `-k` turns off the server check that `--cacert` is there to do.

**`kubectl get --raw`**: the quickest option, uses your kubeconfig, starts nothing.

```bash
k get --raw /                                   # list every top-level path
k get --raw /apis | jq -r '.groups[].name'      # every named group
k get --raw /apis/apps/v1 | jq -r '.resources[].name'
k get --raw '/readyz?verbose'
```

**`kubectl proxy`**: a local HTTP server that forwards to the API server with your kubeconfig's credentials. Useful for a browser or a script that can't do client certificates.

```bash
k proxy &                                       # Starting to serve on 127.0.0.1:8001
curl http://localhost:8001/api/v1/namespaces/default/pods
curl http://localhost:8001/apis/apps/v1/deployments
k proxy --port=8080 &                           # another port
kill %1                                          # stop it when done
```

It's plain HTTP on localhost, so `curl -k` does nothing there. Requests carry **your** identity, so they're allowed exactly what your kubeconfig user is.

**`kubectl proxy` is not kube-proxy.** kube-proxy ([02-09](../02-core-concepts/09-kube-proxy.md)) is the node component that turns Services into iptables or IPVS rules. `kubectl proxy` is a client-side process you start for yourself.

## 5. Discovering groups and versions

```bash
k api-resources                                 # NAME, SHORTNAMES, APIVERSION, NAMESPACED, KIND
k api-resources | grep -i deployment            # deployments  deploy  apps/v1  true  Deployment
k api-resources --api-group=apps                # one group
k api-resources --api-group=''                  # the core group only
k api-resources -o wide                         # + VERBS
k api-resources --namespaced=false              # cluster-scoped resources
k api-versions                                  # every group/version the server serves
k explain deploy | head -3                      # GROUP: apps, KIND, VERSION
```

## 6. Corrections to the slides

| Slide | Correct |
|---|---|
| `/extensions` shown as an API group | Removed. Its resources moved to `apps`, `networking.k8s.io` and `policy`; the last ones were dropped in 1.22. Current clusters don't serve it |
| `"selfLink": "/api/v1/pods"` in the PodList | `selfLink` hasn't been filled in since 1.20 |
| `/healthz` as the health endpoint | Deprecated since 1.16; use `/livez` and `/readyz` |
| `/logs` for "integrating with third-party logging" | It serves log files from the control-plane node's `/var/log`, and is off by default in recent releases. Log shipping uses node agents (Fluent Bit and similar) |
| `/swagger-2.0.0.json` in the path list | Removed long ago; the schema is at `/openapi/v2` and `/openapi/v3` |
| `curl ... -k --cacert ca.crt` | Pick one: `--cacert` verifies the server, `-k` skips verification |
| `curl http://localhost:8001 -k` | Plain HTTP; `-k` has no effect |

---

## Exam angle

- **RBAC tasks hinge on the group.** Deployments are `apiGroups: ["apps"]`, Pods are `[""]`. Get it from `k api-resources | grep -i <kind>` (APIVERSION column, part before `/`), or skip the question entirely with `k create role ... --verb=get,list --resource=deployments`, which fills the group in for you.
- **Subresources are separate resources in RBAC:** `pods/log` for `k logs`, `pods/exec` for `k exec`, `deployments/scale` for `k scale`. A role on `pods` alone allows neither logs nor exec.
- **Verify with `k auth can-i list deployments.apps --as <user> -n <ns>`.** The `resource.group` form removes any doubt about which group you mean.
- **To see the exact REST path kubectl uses**, add `-v=6`. To call one by hand, `k get --raw <path>` is faster than `kubectl proxy` plus `curl`.
- **Trap:** "kube-proxy" in a task means the node component in `kube-system`, never `kubectl proxy`.

## References

- [The Kubernetes API](https://kubernetes.io/docs/concepts/overview/kubernetes-api/) — "Discovery API" and "API groups and versioning"
- [API Overview](https://kubernetes.io/docs/reference/using-api/) — "API groups": the core group at `/api/v1` and named groups at `/apis/$GROUP_NAME/$VERSION`
- [Kubernetes API Concepts](https://kubernetes.io/docs/reference/using-api/api-concepts/) — URL structure, verbs, watch
- [Use an HTTP Proxy to Access the Kubernetes API](https://kubernetes.io/docs/tasks/extend-kubernetes/http-proxy-access-api/) — `kubectl proxy` and exploring the API with `curl`

## Related notes

- CKAD: [API Groups](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/04-api-groups.md) — the developer's view
- CKAD: [API Versions](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/10-api-versions.md) — alpha, beta and stable versions within a group
