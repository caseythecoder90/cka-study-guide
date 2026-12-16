# 17 — Network Policies

By default **every Pod can reach every other Pod** in the cluster, in every namespace. A **NetworkPolicy** restricts that with allow rules, based on labels, namespaces, IP ranges and ports. It's enforced by the **CNI plugin**, not by Kubernetes itself: Calico and Cilium enforce policies, Flannel doesn't. On a CNI that doesn't enforce them, a policy is accepted and silently does nothing.

```bash
k get pods -n kube-system | grep -Ei 'calico|cilium|flannel|weave'   # which CNI runs here
```

---

## 1. The model

- **A policy selects Pods** (`spec.podSelector`) in **its own namespace** and makes them **isolated** in one or both directions (`policyTypes: [Ingress, Egress]`).
- **Ingress** = connections **into** the selected Pods. **Egress** = connections **out of** them. The direction is who *opened* the connection: replies to an allowed connection are allowed automatically, so you never write a rule for the response.
- **A Pod that no policy selects is wide open.** Once any policy selects it for a direction, everything in that direction is denied except what some policy allows.
- **Rules only allow.** There's no deny rule. Several policies on one Pod add up (union); order doesn't matter.
- **Both ends must agree.** Pod A → Pod B needs A's egress to allow it (if A is egress-isolated) **and** B's ingress to allow it (if B is ingress-isolated).
- **Layer 3/4 only:** IPs, TCP/UDP/SCTP ports. No HTTP paths, hostnames or methods (section 7).
- **Always allowed:** traffic from the Pod's own node (so kubelet probes keep working), and a Pod to itself.

## 2. Anatomy

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: db-policy
  namespace: prod                  # the policy only acts in this namespace
spec:
  podSelector:                     # WHICH Pods this protects ({} = all in namespace)
    matchLabels:
      role: db
  policyTypes: [Ingress, Egress]   # which directions become isolated
  ingress:                         # list of rules: a connection matching ANY rule is allowed
  - from:                          # sources: ANY entry matches (OR)
    - podSelector:                 #   Pods in THIS namespace
        matchLabels: {role: api}
    - namespaceSelector:           #   all Pods in matching namespaces
        matchLabels: {team: ops}
    - ipBlock:                     #   an IP range (cluster-external addresses)
        cidr: 172.17.0.0/16
        except: [172.17.1.0/24]
    ports:                         # AND one of these ports (omit = all ports)
    - protocol: TCP
      port: 5432
  egress:
  - to:
    - ipBlock: {cidr: 10.0.0.0/24}
    ports:
    - protocol: TCP
      port: 32000
      endPort: 32768               # a port range
```

### How the lists combine

Every `-` changes the meaning, so read the dashes first.

| Level | Combined with | Meaning |
|---|---|---|
| Items under `ingress:` / `egress:` (each `- from:` or `- to:` / `- ports:` starting a new item) | **OR** | Each item is one **rule**; traffic is allowed if it matches **any** rule |
| Entries inside one rule's `from:` / `to:` | **OR** | Any one source/destination matches |
| Entries inside one rule's `ports:` | **OR** | Any one port matches |
| `from`/`to` **and** `ports` of the **same** rule | **AND** | Must match a listed peer **and** a listed port |
| `namespaceSelector` + `podSelector` in the **same** peer entry (no dash between) | **AND** | Pod with that label in a namespace with that label (section 3) |
| An omitted `from`/`to` or `ports` in a rule | — | Matches everything: any peer, or any port |

Two peers and two ports, written four ways:

**A. One rule: peer AND port.** Only `app=web` Pods, only on 8080.

```yaml
ingress:
- from:
  - podSelector: {matchLabels: {app: web}}
  ports:                           # no dash: same rule as the from above
  - {protocol: TCP, port: 8080}
```

**B. Two rules: peer OR port.** `app=web` on **any** port, **plus anyone** on 8080. Usually a mistake.

```yaml
ingress:
- from:
  - podSelector: {matchLabels: {app: web}}
- ports:                           # dash: a second rule with no from = any source
  - {protocol: TCP, port: 8080}
```

**C. One rule, two peers, two ports: every combination.** `web` or `admin` Pods, each on 8080 or 9090.

```yaml
ingress:
- from:
  - podSelector: {matchLabels: {app: web}}
  - podSelector: {matchLabels: {app: admin}}
  ports:
  - {protocol: TCP, port: 8080}
  - {protocol: TCP, port: 9090}
```

**D. Two rules: specific pairs.** `web` only on 8080, `admin` only on 9090.

```yaml
ingress:
- from:
  - podSelector: {matchLabels: {app: web}}
  ports:
  - {protocol: TCP, port: 8080}
- from:
  - podSelector: {matchLabels: {app: admin}}
  ports:
  - {protocol: TCP, port: 9090}
```

Egress works the same way with `to:` in place of `from:`. When a task pairs specific sources with specific ports, you need one rule per pair (D). `k describe netpol` shows each rule as a separate block, which makes A vs B easy to check.

There's no `kubectl create networkpolicy`. Copy from the docs page (section "The NetworkPolicy resource"), or check fields with `k explain networkpolicy.spec.ingress.from`.

## 3. The AND/OR trap

The one YAML detail that decides most exam tasks: whether `namespaceSelector` and `podSelector` are in **one list item** or **two**.

![One list item with namespaceSelector team=ops and podSelector app=prom under the same dash allows only Pods labelled app=prom that are in namespaces labelled team=ops: AND. Two list items, each with its own dash, allow every Pod in team=ops namespaces, or app=prom Pods in the policy's own namespace: OR](./diagrams/16-netpol-and-vs-or.svg)

Check how Kubernetes read yours: `k describe netpol <name>` prints `NamespaceSelector: ... PodSelector: ...` on one line for AND, and as separate entries for OR.

**Selecting a namespace by name:** every namespace carries the label `kubernetes.io/metadata.name=<name>`, set by the control plane. Use it when the task names a namespace and its other labels don't help:

```yaml
- namespaceSelector:
    matchLabels:
      kubernetes.io/metadata.name: monitoring
```

## 4. Reading policies: what does this allow?

| Spec | Effect on the selected Pods |
|---|---|
| `podSelector: {}` | Selects **every Pod** in the policy's namespace |
| `policyTypes: [Ingress]` and no `ingress:` | **Deny all** incoming |
| `ingress: [{}]` (one empty rule) | **Allow all** incoming |
| Rule with `ports:` but no `from:` | Any source, only those ports |
| Rule with `from:` but no `ports:` | Those sources, all ports |
| `from: [{podSelector: {}}]` | All Pods **in the same namespace** (not other namespaces) |
| `from: [{namespaceSelector: {}}]` | All Pods in **all namespaces** |
| No `policyTypes`, only an `egress:` section | **Ingress and Egress** both isolated: `Ingress` is always implied. All ingress is now denied |
| `port: 80` on traffic sent to a Service on port 80 that targets `targetPort: 8080` | **Doesn't match.** Policies see the Pod's port after the Service translates it: use `8080` |
| `port: http` | A **named** container port (`containers[].ports[].name: http`) |

## 5. Worked examples

### Example 1: default deny, then allow DNS

Locking down a namespace: deny everything, then add back what's needed. **Default-deny egress also blocks DNS**, so Service names stop resolving until you allow port 53 to CoreDNS.

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: shop
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: shop
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: kube-system
      podSelector:                 # same list item: CoreDNS Pods in kube-system
        matchLabels:
          k8s-app: kube-dns
    ports:
    - {protocol: UDP, port: 53}
    - {protocol: TCP, port: 53}
```

### Example 2: three tiers, both directions

![Namespace shop has a default deny for ingress and egress. Traffic from the internet or ingress controller reaches frontend (app=frontend) on TCP 80; frontend reaches backend (app=backend) on TCP 5000; backend reaches db (app=db) on TCP 3306. Frontend and backend also reach CoreDNS (k8s-app=kube-dns) in kube-system on UDP and TCP 53](./diagrams/17-netpol-three-tier.svg)

This is the course's web → API → database example (ports 80, 5000, 3306). Its five rules map onto the policies below: ingress 80 and egress 5000 on frontend, ingress 5000 and egress 3306 on backend, ingress 3306 on db.

With Example 1 in place, each hop needs **egress on the sender and ingress on the receiver**:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: frontend
  namespace: shop
spec:
  podSelector: {matchLabels: {app: frontend}}
  policyTypes: [Ingress, Egress]
  ingress:
  - ports:                         # no from: any source (ingress controller, users)
    - {protocol: TCP, port: 80}
  egress:
  - to:
    - podSelector: {matchLabels: {app: backend}}
    ports:
    - {protocol: TCP, port: 5000}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: backend
  namespace: shop
spec:
  podSelector: {matchLabels: {app: backend}}
  policyTypes: [Ingress, Egress]
  ingress:
  - from:
    - podSelector: {matchLabels: {app: frontend}}
    ports:
    - {protocol: TCP, port: 5000}
  egress:
  - to:
    - podSelector: {matchLabels: {app: db}}
    ports:
    - {protocol: TCP, port: 3306}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: db
  namespace: shop
spec:
  podSelector: {matchLabels: {app: db}}
  policyTypes: [Ingress]           # db opens no connections; default-deny already blocks its egress
  ingress:
  - from:
    - podSelector: {matchLabels: {app: backend}}
    ports:
    - {protocol: TCP, port: 3306}
```

Without the default-deny of Example 1, you'd only need the `ingress` parts: unselected directions stay open.

### Example 3: another namespace, one app, one port

"Allow Prometheus Pods (`app=prometheus`) from namespace `monitoring` to scrape port 9090 on every Pod in `payments`, and nothing else from outside."

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-prometheus-scrape
  namespace: payments              # policy lives with the Pods it protects
spec:
  podSelector: {}
  policyTypes: [Ingress]
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: monitoring
      podSelector:                 # no dash: AND
        matchLabels:
          app: prometheus
    ports:
    - {protocol: TCP, port: 9090}
  - from:                          # second rule: payments Pods still talk to each other
    - podSelector: {}
```

The second rule matters: once `podSelector: {}` isolates every Pod in `payments`, they also lose access to *each other* unless something allows it.

### Example 4: several sources, different ports

"api Pods accept 443 from the `web` namespace, and 9443 (admin) only from Pods labelled `role=admin-tool` in the same namespace."

```yaml
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
  - from:                          # rule 1
    - namespaceSelector:
        matchLabels: {kubernetes.io/metadata.name: web}
    ports:
    - {protocol: TCP, port: 443}
  - from:                          # rule 2
    - podSelector: {matchLabels: {role: admin-tool}}
    ports:
    - {protocol: TCP, port: 9443}
```

Putting both sources and both ports in **one** rule would allow `web` → 9443 and admin-tool → 443 as well: a rule is "any source AND any port", so different port sets need separate rules.

### Example 5: egress outside the cluster

"Batch Pods may reach only the external API at `203.0.113.0/24` on HTTPS, and nothing in that range's `203.0.113.128/25` half; plus DNS."

```yaml
spec:
  podSelector: {matchLabels: {app: batch}}
  policyTypes: [Egress]
  egress:
  - to:
    - ipBlock:
        cidr: 203.0.113.0/24
        except: [203.0.113.128/25]
    ports:
    - {protocol: TCP, port: 443}
  - to:
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}
      podSelector: {matchLabels: {k8s-app: kube-dns}}
    ports:
    - {protocol: UDP, port: 53}
    - {protocol: TCP, port: 53}
```

Use `ipBlock` for addresses **outside** the cluster. Pod IPs change; select Pods by label instead. Port ranges: `port: 30000` + `endPort: 32767` (numeric ports only).

### Example 6: the course's db-policy (same app name in several namespaces)

The API Pods in `dev`, `test` and `prod` all carry `name: api-pod`. Only the one in `prod` may reach the DB on 3306:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: db-policy
  namespace: prod                  # set it: otherwise it lands in your current namespace
spec:
  podSelector:
    matchLabels:
      role: db
  policyTypes: [Ingress]
  ingress:
  - from:
    - podSelector:
        matchLabels:
          name: api-pod
      namespaceSelector:           # no dash: AND
        matchLabels:
          kubernetes.io/metadata.name: prod
    ports:
    - {protocol: TCP, port: 3306}
```

How each variant changes who gets in:

| `from` entry | API Pod in prod | API Pods in dev, test | Any other Pod in prod |
|---|:-:|:-:|:-:|
| `podSelector` only | yes | **no**: a lone podSelector means the policy's own namespace | no |
| `podSelector` AND `namespaceSelector` prod (above) | yes | no | no |
| `namespaceSelector` prod only | yes | no | **yes** |
| `podSelector` and `namespaceSelector` as **two** items (OR) | yes | no | **yes**: all of prod matches the second item |

Because the policy already lives in `prod`, the first and second rows behave the same here. The `namespaceSelector` matters when the allowed Pods are in **another** namespace, for example an `api-pod` in `prod` reaching a DB in `data`.

## 6. Apply, inspect, test

```bash
k apply -f netpol.yaml
k get netpol -n shop                       # POD-SELECTOR column
k describe netpol backend -n shop          # how the API read the rules (AND vs OR)
k get pods -n shop --show-labels           # do the labels in the policy exist?
k get ns --show-labels                     # namespace labels for namespaceSelector
k label ns monitoring team=ops             # add a label a policy expects
```

**Test from a Pod with the right labels** (the labels decide what's allowed):

```bash
k -n shop run t --rm -it --image=busybox --restart=Never --labels=app=frontend -- \
  wget -qO- -T 2 http://backend:5000       # should succeed
k -n shop run t --rm -it --image=busybox --restart=Never --labels=app=other -- \
  wget -qO- -T 2 http://backend:5000       # should time out
k -n shop exec deploy/frontend -- nc -zv -w 2 backend 5000   # from an existing Pod
k -n shop exec deploy/frontend -- nslookup backend           # DNS still works?
```

A blocked connection **times out** (packets dropped); `connection refused` means the network let it through and nothing listened. Troubleshooting order: Pod labels → policy `podSelector` → `from`/`to` selectors and AND/OR → ports (Pod port, not Service port) → egress on the client side and DNS → is the CNI enforcing at all (section 7).

## 7. Which CNI plugins enforce policies

| Plugin | Enforces NetworkPolicy |
|---|---|
| Calico, Cilium, kube-router, Antrea | Yes |
| Flannel | No (pair it with Calico, the "Canal" setup, to get policies) |
| Weave Net, Romana | Did, but no longer maintained: don't expect them on a current cluster |

A cluster whose CNI doesn't enforce policies **accepts** them without any error or warning: the object exists and nothing is blocked. If a correct-looking policy has no effect, check the CNI first.

## 8. What NetworkPolicy can't do

| Wanted | Use instead |
|---|---|
| Route or filter by **URL path**, host name, HTTP method | **Ingress** (`/api` → one Service, `/` → another) or **Gateway API** HTTPRoute (course section 9); L7 policies in Cilium or a service mesh |
| Explicit deny rules, cluster-wide defaults | CNI-specific policies (Calico `GlobalNetworkPolicy`, Cilium `CiliumClusterwideNetworkPolicy`), AdminNetworkPolicy |
| Select a Service by name | Select its Pods by label |
| Select nodes | `ipBlock` with node IPs |
| TLS, logging of blocked traffic | Service mesh, CNI features |

If an exam task routes `/path` to a Service, it's an Ingress or HTTPRoute task, not a NetworkPolicy task.

## 9. Corrections to the slides

| Slide or lecture | Correct |
|---|---|
| "Kubernetes is configured by default with an all allow rule" | There's no rule object: traffic is open because no policy selects the Pods. The first policy that selects a Pod closes that direction for it |
| Supported solutions: kube-router, Calico, Romana, Weave Net | Romana and Weave Net are no longer maintained. Current enforcing plugins: Calico, Cilium, kube-router, Antrea |
| db-policy YAML: `ingress` (no colon) | `ingress:` with a colon; the slide's version fails to parse |
| db-policy YAML without `metadata.namespace` | It's created in your current namespace. Set `namespace: prod` or use `-n prod` |
| "Once this policy is created, it blocks all other traffic to the pod" | Only in the directions listed in `policyTypes`, and traffic from the Pod's own node is still allowed |

---

## Exam angle

- **Read the task for four things:** which Pods are protected (→ `podSelector` + namespace of the policy), direction (→ `policyTypes`), who may connect (→ `from`/`to`, AND or OR), which ports. Write it in that order.
- **Start from the docs YAML** ("The NetworkPolicy resource" section) and delete what you don't need; there's no generator.
- **Verify both ways:** one test Pod with the allowed labels (succeeds) and one without (times out). Use `--labels` on `k run`.
- **Common trap:** a "choose the right policy" task offers several files; pick the least permissive that still allows the stated traffic. Check AND/OR dashes and ports first.
- **Don't forget:** DNS egress after an egress deny, the Service-port vs Pod-port difference, and that the policy goes in the namespace of the Pods it protects.

## References

- [Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/) — "The NetworkPolicy resource" (full example to copy), "Behavior of to and from selectors" (AND/OR), "Default policies", "Targeting a range of ports", "Targeting a Namespace by its name"
- [Declare Network Policy](https://kubernetes.io/docs/tasks/administer-cluster/declare-network-policy/) — testing with a labelled busybox Pod

## Related notes

- CKAD: [Network policies](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/07-services-and-networking/01-network-policies.md) — the developer's view
- CKAD: [Selectors and rules](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/07-services-and-networking/02-network-policy-selectors-and-rules.md) — more selector practice
