# Exam facts — recall sheet

> Everything you would otherwise have to hunt for during the exam: paths on a node, ports, flags, certificate locations, version-skew rules. Grouped by topic, not by course section, because tasks are. Updated in the same PR as every chapter.
>
> Values below are kubeadm defaults. A task cluster can differ — when in doubt, read the static Pod manifest or `ps aux | grep <component>` on the node rather than trusting this sheet.

## The exam itself

| Fact | Value |
|---|---|
| Format | Performance-based: tasks on live clusters, in a PSI remote desktop |
| Tasks / time | 15-20 tasks in 2 hours |
| Passing score | 66% |
| Validity | 2 years |
| Included | One free retake, two killer.sh simulator sessions |
| Allowed resources | kubernetes.io docs and blog (plus any others the candidate handbook lists). Confirm the current list before the exam |
| Domains and weights | Troubleshooting 30% · Cluster Architecture, Installation & Configuration 25% · Services & Networking 20% · Workloads & Scheduling 15% · Storage 10% |
| First thing in every task | Run the `kubectl config use-context ...` line the task gives you. Wrong cluster = zero points |

## Paths on a control-plane node (kubeadm)

| What | Path |
|---|---|
| Static Pod manifests (API server, etcd, scheduler, controller manager) | `/etc/kubernetes/manifests/` |
| Cluster PKI (CA, API server, front proxy, SA keys) | `/etc/kubernetes/pki/` |
| etcd PKI | `/etc/kubernetes/pki/etcd/` |
| Admin kubeconfig | `/etc/kubernetes/admin.conf` |
| Component kubeconfigs | `/etc/kubernetes/{kubelet,controller-manager,scheduler,super-admin}.conf` |
| kubelet config (includes `staticPodPath`) | `/var/lib/kubelet/config.yaml` |
| kubelet systemd drop-in | `/usr/lib/systemd/system/kubelet.service.d/10-kubeadm.conf` (path varies by distro: also check `/etc/systemd/system/kubelet.service.d/`) |
| etcd data directory | `/var/lib/etcd` |
| CNI config | `/etc/cni/net.d/` |
| CNI plugin binaries | `/opt/cni/bin/` |
| User kubeconfig | `~/.kube/config` (or `$KUBECONFIG`) |

## Ports

| Component | Port |
|---|---|
| kube-apiserver | 6443 |
| etcd client / peer | 2379 / 2380 |
| kubelet API | 10250 |
| kube-scheduler | 10259 |
| kube-controller-manager | 10257 |
| kube-proxy health | 10256 |
| kube-proxy metrics (`/proxyMode` shows the mode) | 10249 |
| NodePort range | 30000-32767, TCP and UDP |
| CNI, between nodes | Flannel UDP 8472 · Calico UDP 4789 (VXLAN) or TCP 179 (BGP) |

## How each component runs (kubeadm)

| Component | Runs as | Fix it with | Chapter |
|---|---|---|---|
| kube-apiserver, etcd, kube-scheduler, kube-controller-manager | Static Pods on control plane nodes | Edit `/etc/kubernetes/manifests/<component>.yaml`; kubelet recreates the Pod | [02-01](02-core-concepts/01-cluster-architecture.md) |
| kubelet | systemd service on every node — **not installed by kubeadm** | `systemctl`, `journalctl -u kubelet`, `/var/lib/kubelet/config.yaml` | [02-01](02-core-concepts/01-cluster-architecture.md) |
| containerd | systemd service on every node | `systemctl status containerd`, `crictl` | [02-01](02-core-concepts/01-cluster-architecture.md) |
| kube-proxy | DaemonSet in `kube-system` | `kubectl -n kube-system logs ds/kube-proxy`, ConfigMap `kube-proxy` | [02-01](02-core-concepts/01-cluster-architecture.md) |
| CoreDNS | Deployment in `kube-system` (Service `kube-dns`) | `kubectl -n kube-system ...` | [02-01](02-core-concepts/01-cluster-architecture.md) |

## Architecture rules

| Fact | Value | Chapter |
|---|---|---|
| Only component that talks to etcd | kube-apiserver | [02-01](02-core-concepts/01-cluster-architecture.md) |
| API server request pipeline | Authentication (401) → authorization (403) → mutating admission → schema validation (422) → validating admission → etcd | [02-05](02-core-concepts/05-kube-apiserver.md) |
| How components "monitor" the API server | List, then a long-lived **watch** over HTTPS; the scheduler watches Pods with empty `spec.nodeName` and POSTs to `pods/<name>/binding` | [02-05](02-core-concepts/05-kube-apiserver.md) |
| Component kubeconfigs (kubeadm) | `/etc/kubernetes/{scheduler,controller-manager,kubelet,admin,super-admin}.conf` | [02-05](02-core-concepts/05-kube-apiserver.md) |
| Where kube-apiserver's options are | kubeadm `/etc/kubernetes/manifests/kube-apiserver.yaml` · from scratch `/etc/systemd/system/kube-apiserver.service` · either `ps -aux \| grep kube-apiserver` | [02-05](02-core-concepts/05-kube-apiserver.md) |
| kube-apiserver flags kubeadm sets | `--authorization-mode=Node,RBAC`, `--enable-admission-plugins=NodeRestriction`, `--service-cluster-ip-range=10.96.0.0/12`, `--etcd-servers=https://127.0.0.1:2379`, `--secure-port=6443` | [02-05](02-core-concepts/05-kube-apiserver.md) |
| kube-apiserver certificates (kubeadm, under `/etc/kubernetes/pki/`) | serving `apiserver.crt` · client CA `ca.crt` · to etcd `apiserver-etcd-client.*` · to kubelets `apiserver-kubelet-client.*` · to aggregated APIs `front-proxy-client.*` · SA tokens `sa.key`/`sa.pub` | [02-05](02-core-concepts/05-kube-apiserver.md) |
| Removed flags still on old slides | `--insecure-port`, `--experimental-encryption-provider-config` (→ `--encryption-provider-config`), `--enable-swagger-ui`, `--kubelet-https`, `--apiserver-count`, admission plugin `Initializers` | [02-05](02-core-concepts/05-kube-apiserver.md) |
| Kubernetes binaries download | `https://dl.k8s.io/release/<version>/bin/linux/amd64/<binary>` | [02-05](02-core-concepts/05-kube-apiserver.md) |
| Controller | Loop: watch → compare desired vs actual → act, through the API server | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| Node controller timings | `--node-monitor-period=5s` · `--node-monitor-grace-period=50s` (was 40s) → `Ready=Unknown` + taint `node.kubernetes.io/unreachable` | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| Pod eviction from a failed node | Taint-based: default toleration `tolerationSeconds: 300` added by `DefaultTolerationSeconds`. **`--pod-eviction-timeout` removed** | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| kube-controller-manager | One binary, ~45 controllers; port 10257; `--controllers=*` (all defaults), `foo` enable, `-foo` disable | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| Disabled-by-default controllers | `bootstrap-signer-controller`, `token-cleaner-controller`, `selinux-warning-controller`. kubeadm: `--controllers=*,bootstrapsigner,tokencleaner` | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| Leader election | `--leader-elect=true` (default): one active controller manager (and scheduler); lock is a `Lease` in `kube-system` | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| kube-controller-manager flags kubeadm sets | `--bind-address=127.0.0.1`, `--kubeconfig=/etc/kubernetes/controller-manager.conf`, `--use-service-account-credentials=true`, `--cluster-signing-cert-file/key-file=pki/ca.crt/.key`, `--service-account-private-key-file=pki/sa.key`, `--root-ca-file=pki/ca.crt` | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| Removed controller manager flags on old slides | `--address` (→ `--bind-address`), `--pod-eviction-timeout` | [02-06](02-core-concepts/06-kube-controller-manager.md) |
| Scheduler's job | Decides the node only (writes `spec.nodeName` via a Binding); the kubelet creates the Pod | [02-07](02-core-concepts/07-kube-scheduler.md) |
| Scheduling phases | **Filter** (remove nodes that cannot run it) → **Score** (rank the rest) → bind. Filtering uses **requests**, not live usage | [02-07](02-core-concepts/07-kube-scheduler.md) |
| Scores | Each scoring plugin returns **0-100**, summed by weight (old slides: 0-10). Ties broken at random. Default resource strategy `LeastAllocated` (most free wins) | [02-07](02-core-concepts/07-kube-scheduler.md) |
| No node fits | Pod stays `Pending`, event `FailedScheduling: 0/N nodes are available: ...` naming each failing filter | [02-07](02-core-concepts/07-kube-scheduler.md) |
| Pending with `Events: <none>` | No scheduler looked at it: scheduler down, or a `schedulerName` nobody serves. A scheduler that tried leaves `FailedScheduling` | [03-01](03-scheduling/01-manual-scheduling.md) |
| Manual scheduling | `spec.nodeName: <node>` at creation. Immutable afterwards: `replace --force -f` with it set, or POST a `Binding` to `/api/v1/namespaces/<ns>/pods/<pod>/binding` (Pending Pods only) | [03-01](03-scheduling/01-manual-scheduling.md) |
| `nodeName` bypasses | nodeSelector, affinity, `NoSchedule` taints, resource fit (fails `OutOfcpu`/`OutOfmemory`). Still enforced: `NoExecute` taints (kubelet evicts) | [03-01](03-scheduling/01-manual-scheduling.md) |
| Where `nodeName` is set | Only on Pod objects. Not on Deployment/ReplicaSet/StatefulSet templates. DaemonSet Pods get node affinity on `metadata.name`, then the scheduler binds | [03-01](03-scheduling/01-manual-scheduling.md) |
| Label syntax | Key `[prefix/]name`, name ≤63 chars; value ≤63 chars (may be empty); alphanumeric at both ends, `-_.` inside. Case-sensitive. Quote numbers and booleans | [03-02](03-scheduling/02-labels-and-selectors.md) |
| Selector logic | Comma = AND, no OR (use `in (a,b)`). Extra labels on the object are ignored. Matches every object with those labels in the namespace | [03-02](03-scheduling/02-labels-and-selectors.md) |
| Selector forms | Service and RC: plain map, equality only · RS, Deployment, DaemonSet, StatefulSet, Job: `matchLabels` / `matchExpressions` (`In`, `NotIn`, `Exists`, `DoesNotExist`). Template labels must satisfy the selector. Deployment selector immutable | [03-02](03-scheduling/02-labels-and-selectors.md) |
| Annotations | Metadata that cannot be selected on. `kubectl annotate <obj> k=v`, remove with `k-` | [03-02](03-scheduling/02-labels-and-selectors.md) |
| Taint effects | `NoSchedule`: no new Pods · `PreferNoSchedule`: avoid if possible · `NoExecute`: no new Pods **and evict** running ones that do not tolerate it | [03-03](03-scheduling/03-taints-and-tolerations.md) |
| Taint vs toleration | Taint on the node keeps Pods out; toleration on the Pod only **permits** it there. To send a Pod to a node, add nodeSelector/affinity | [03-03](03-scheduling/03-taints-and-tolerations.md) |
| Toleration matching | `operator: Equal` (default) needs key + value · `Exists` key only, no value · empty `effect` = all effects · no key + `Exists` = every taint · `tolerationSeconds` for `NoExecute` only | [03-03](03-scheduling/03-taints-and-tolerations.md) |
| Control-plane taint (kubeadm) | `node-role.kubernetes.io/control-plane:NoSchedule` (old key `.../master` deprecated). Remove: `kubectl taint nodes <cp> node-role.kubernetes.io/control-plane:NoSchedule-` | [03-03](03-scheduling/03-taints-and-tolerations.md) |
| Built-in node taints | `node.kubernetes.io/` + `not-ready`, `unreachable` (NoExecute; Pods get 300 s tolerations by default), `memory-pressure`, `disk-pressure`, `pid-pressure`, `network-unavailable`, `unschedulable` (cordon) | [03-03](03-scheduling/03-taints-and-tolerations.md) |
| `nodeSelector` | `spec.nodeSelector` (Deployment: `spec.template.spec.nodeSelector`). Exact, case-sensitive match; several labels ANDed; no OR, NOT or preference (use node affinity). No match = Pending | [03-04](03-scheduling/04-node-selectors.md) |
| Built-in node labels | `kubernetes.io/hostname`, `kubernetes.io/os`, `kubernetes.io/arch`, `node.kubernetes.io/instance-type`, `topology.kubernetes.io/zone` / `region` | [03-04](03-scheduling/04-node-selectors.md) |
| Label removed after scheduling | Running Pods stay (IgnoredDuringExecution). Kubelets cannot set `node-restriction.kubernetes.io/` labels (NodeRestriction) | [03-04](03-scheduling/04-node-selectors.md) |
| Node affinity types | `requiredDuringSchedulingIgnoredDuringExecution` (must match, else Pending) · `preferredDuringSchedulingIgnoredDuringExecution` (weight 1-100, best effort). `...RequiredDuringExecution` was never implemented; to evict running Pods use a `NoExecute` taint | [03-05](03-scheduling/05-node-affinity.md) |
| Affinity operators | `In`, `NotIn` (also matches nodes without the label), `Exists`, `DoesNotExist` (no `values`), `Gt`, `Lt` (one integer, node affinity only) | [03-05](03-scheduling/05-node-affinity.md) |
| Affinity logic | `nodeSelectorTerms` entries ORed · expressions in one `matchExpressions` ANDed · `nodeSelector` + `nodeAffinity` both required. Path `spec.affinity.nodeAffinity` (Deployment: under `spec.template.spec`) | [03-05](03-scheduling/05-node-affinity.md) |
| Dedicate a node | Taint it (keeps others out) **and** label it (affinity keeps your Pods in); Pods get a toleration **and** required affinity or nodeSelector. A taint is not a label | [03-06](03-scheduling/06-node-affinity-vs-taints-and-tolerations.md) |
| All Pods on a node | `kubectl get pods -A -o wide --field-selector spec.nodeName=<node>` | [03-06](03-scheduling/06-node-affinity-vs-taints-and-tolerations.md) |
| Units | CPU: `1` = `1000m`, `0.1` = `100m`, min `1m`. Memory: `Mi`/`Gi` (powers of 2) vs `M`/`G` (powers of 10); `1K` invalid (use `k`); `400m` memory = 0.4 bytes. See [resource-units.md](resource-units.md) | [03-07](03-scheduling/07-resource-requirements.md) |
| Requests vs limits | Requests: scheduler, guaranteed amount. Limits: max at runtime. CPU over limit = throttled; memory over limit = `OOMKilled` (exit 137). No defaults unless a LimitRange sets them. Limit only → request = limit | [03-07](03-scheduling/07-resource-requirements.md) |
| QoS classes | `Guaranteed` (requests = limits, CPU and memory, every container) · `Burstable` · `BestEffort` (none set; evicted first). `.status.qosClass` | [03-07](03-scheduling/07-resource-requirements.md) |
| LimitRange | Namespaced; per container: `default` (limit), `defaultRequest`, `max` (limit), `min` (request), `maxLimitRequestRatio`. Admission only: existing Pods unchanged. No generator | [03-07](03-scheduling/07-resource-requirements.md) |
| ResourceQuota (resources) | Namespace totals: `requests.cpu`, `requests.memory`, `limits.cpu`, `limits.memory`, `pods`, `count/<res>.<group>`. With a compute quota every new Pod must set that value. Rejections show in `kubectl describe rs` | [03-07](03-scheduling/07-resource-requirements.md) |
| DaemonSet | One Pod per eligible node, no `replicas`. No `kubectl create` generator: convert a Deployment (change kind; delete replicas, strategy, status). Control plane needs a `node-role.kubernetes.io/control-plane` toleration | [03-08](03-scheduling/08-daemonsets.md) |
| How DaemonSets schedule | Controller (kube-controller-manager) watches Nodes, Pods, DaemonSets; per node: should run vs runs. Creates Pods with node affinity `matchFields metadata.name In [<node>]`; default scheduler binds (since v1.12). Node label changes add/remove daemon Pods | [03-08](03-scheduling/08-daemonsets.md) |
| DaemonSet updates | `RollingUpdate` (default; `maxUnavailable` 1, `maxSurge` 0) or `OnDelete`. `rollout status/history/undo ds/<name>` | [03-08](03-scheduling/08-daemonsets.md) |
| Static Pods | Created by the kubelet from files in `staticPodPath` (kubeadm: `/etc/kubernetes/manifests`, set on every node). Find it: `ps -aux \| grep kubelet` → `--config` file → `grep staticPodPath` (old flag: `--pod-manifest-path`, deprecated). Pods only. Add file = create, edit = recreate (Pod gone until the old one fully terminates, often 30 s+), remove = delete; rescan every 20 s (`fileCheckFrequency`). Files starting with `.` ignored; any other file (`.bak`, vim `~`) is read. Pod missing after an edit: `journalctl -u kubelet | grep <file>` for YAML parse errors | [03-09](03-scheduling/09-static-pods.md) |
| Mirror Pods | Name `<pod>-<node>`; namespace from the manifest (`default` if unset); owner kind `Node`; annotation `kubernetes.io/config.mirror`. `kubectl delete` removes only the mirror. Spec cannot use ServiceAccount, ConfigMap, Secret; no ephemeral containers | [03-09](03-scheduling/09-static-pods.md) |
| PriorityClass | Cluster-scoped, `scheduling.k8s.io/v1`, no `spec`: top-level `value` (required, -2147483648 to 1000000000, immutable), `description`, `globalDefault` (one per cluster), `preemptionPolicy` (`PreemptLowerPriority` default, or `Never`; immutable). Names can't start with `system-`. Short name `pc` | [03-10](03-scheduling/10-priority-classes.md) |
| Pod priority | `spec.priorityClassName`; admission copies the value into `spec.priority`. No class + no global default = 0. Missing class = Pod rejected. Existing Pods never change. Built-in: `system-node-critical` 2000001000, `system-cluster-critical` 2000000000 | [03-10](03-scheduling/10-priority-classes.md) |
| Preemption | Pod fits nowhere → evicts strictly lower-priority Pods on one node (graceful termination; PDB best-effort); `status.nominatedNodeName` set. `Never` = no eviction, still first in queue. kubelet node-pressure eviction also ranks by priority | [03-10](03-scheduling/10-priority-classes.md) |
| Multiple schedulers | Pod `spec.schedulerName` (default `default-scheduler`, immutable) must match a profile `schedulerName` in the scheduler's KubeSchedulerConfiguration (`kubescheduler.config.k8s.io/v1`, `--config`). No match = Pending, no events. Second scheduler with `leaderElect: true` needs its own `leaderElection.resourceName` (default lock `kube-scheduler`). Verify: `kubectl get events -o wide` SOURCE | [03-11](03-scheduling/11-multiple-schedulers.md) |
| Scheduler profiles | `profiles[]` in one KubeSchedulerConfiguration, each a `schedulerName` with `plugins.<extensionPoint>.enabled/disabled` (`name: '*'` = all). Points: queueSort, preFilter, filter, postFilter (preemption), preScore, score, reserve, permit, preBind, bind, postBind; `multiPoint` = all. All profiles share one `queueSort`. With `--config`, `--kubeconfig` is ignored: set `clientConnection.kubeconfig: /etc/kubernetes/scheduler.conf` | [03-12](03-scheduling/12-scheduler-profiles.md) |
| Admission controllers | After authn + authz, before etcd: mutating phase, then validating. Writes only, never reads. `--enable-admission-plugins` (adds to defaults; order irrelevant) / `--disable-admission-plugins` in `/etc/kubernetes/manifests/kube-apiserver.yaml`; kubeadm enables `NodeRestriction`. Defaults: `kube-apiserver -h \| grep enable-admission-plugins`. Missing namespace rejected by `NamespaceLifecycle` (default); `NamespaceAutoProvision` creates it | [03-13](03-scheduling/13-admission-controllers.md) |
| Admission webhooks | Mutating runs before validating. `MutatingWebhookConfiguration` / `ValidatingWebhookConfiguration` (`admissionregistration.k8s.io/v1`, cluster-scoped): `clientConfig` (service or url + `caBundle`, port 443), `rules`, required `admissionReviewVersions` + `sideEffects`, `failurePolicy` default `Fail`, timeout 10s. Response: `uid`, `allowed`, base64 `patch` + `patchType: JSONPatch` | [03-14](03-scheduling/14-admission-webhooks.md) |
| metrics-server | Deployment in `kube-system`; scrapes kubelet `/metrics/resource` (:10250, cAdvisor); keeps latest values in memory only (no history); served via APIService `metrics.k8s.io`. Install: release `components.yaml`. Lab fix: `--kubelet-insecure-tls`. `top --sort-by` takes `cpu` or `memory`; `top node` % is of allocatable | [04-01](04-logging-and-monitoring/01-monitoring-cluster-components.md) |
| Container logs | stdout/stderr → `/var/log/pods/<ns>_<pod>_<uid>/<container>/0.log` (symlinks in `/var/log/containers/`) on the Pod's node. kubelet rotation: `containerLogMaxSize` 10Mi, `containerLogMaxFiles` 5. `kubectl logs` without `-c` falls back to the `default-container` annotation or the first container. `--previous` = last instance; logs go when the Pod is deleted | [04-02](04-logging-and-monitoring/02-managing-application-logs.md) |
| Rollouts and revisions | Only `spec.template` changes start a rollout (not `replicas`). Default `RollingUpdate`, 25% surge / 25% unavailable; `Recreate` = all down, then up. `rollout undo` reuses the old ReplicaSet and renumbers it as the newest revision. CHANGE-CAUSE = annotation `kubernetes.io/change-cause` (`--record` deprecated) | [05-01](05-application-lifecycle-management/01-rolling-updates-and-rollbacks.md) |
| ENTRYPOINT and CMD | Container lives as long as its main process. ENTRYPOINT = executable; CMD = default args (or whole command if no ENTRYPOINT). Run-time args replace CMD only; `--entrypoint` replaces ENTRYPOINT. Exec form `["sleep","5"]`, one element per argument; shell form runs under `/bin/sh -c` | [05-02](05-application-lifecycle-management/02-commands-and-arguments-docker.md) |
| Pod `command` / `args` | `command` replaces ENTRYPOINT, `args` replaces CMD. Setting only `command` also drops the image CMD. Lists of **strings** (quote numbers). `kubectl run ... -- x` sets args; `--command -- x` sets command. Not run in a shell: use `["sh","-c","<one string>"]` only for `;` `&&` pipes redirects loops `$VAR` (without `-c`, sh opens its arg as a script file). Immutable on a Pod: edit, then `replace --force` the `/tmp` copy | [05-03](05-application-lifecycle-management/03-commands-and-arguments-kubernetes.md) |
| Environment variables | `env`: `value` (string, quote numbers) or `valueFrom` → `configMapKeyRef` / `secretKeyRef` (`name` + `key`, `optional`) / `fieldRef` / `resourceFieldRef`. `envFrom`: `configMapRef` / `secretRef` (+ `prefix`). `env` beats `envFrom`. Read once at container start: restart after changing the source. Missing source → `CreateContainerConfigError`. Same namespace only | [05-04](05-application-lifecycle-management/04-environment-variables.md) |
| ConfigMaps | `--from-file` = one key per file (whole content); `--from-env-file` = one key per `KEY=value` line. File content under `key: \|` is an opaque string (no `${VAR}` substitution by Kubernetes). Volume: one file per key, hides the mount dir, updates in about a minute; `items` picks/renames keys; `subPath` mounts one file, never updates. Env never updates. `immutable: true`. Max 1 MiB | [05-05](05-application-lifecycle-management/05-configmaps.md) |
| Secrets | `data` = base64 (`echo -n x \| base64`, `-w0` for long values; decode `base64 -d`); `stringData` = plain, encoded by the API server. Types: `generic`→`Opaque`, `tls`→`kubernetes.io/tls`, `docker-registry`→`kubernetes.io/dockerconfigjson`. Volume field is `secret.secretName` (not `name`), files decoded, tmpfs on node, `defaultMode` 0644. Unencrypted in etcd unless encryption at rest (`--encryption-provider-config`). `describe` hides values | [05-06](05-application-lifecycle-management/06-secrets.md) |
| Encryption at rest | kube-apiserver `--encryption-provider-config=/etc/kubernetes/enc/enc.yaml` + volumeMount + hostPath volume. `EncryptionConfiguration` (`apiserver.config.k8s.io/v1`): **first provider encrypts**, all tried on read; `identity: {}` first = no encryption, keep it last. Key: `head -c 32 /dev/urandom \| base64`. Existing Secrets: `k get secrets -A -o json \| k replace -f -`. Verify: `etcdctl get /registry/secrets/<ns>/<n> \| hexdump -C` shows `k8s:enc:aescbc:v1:key1:`. Production: `kms` v2 | [05-07](05-application-lifecycle-management/07-encrypting-secrets-at-rest.md) |
| Multi-container Pods | Shared: one IP (`localhost`, no duplicate ports), Pod-level volumes (each container must mount them), node and Pod lifetime. A crash restarts **only that container**. READY `2/2`. `-c <name>` for `logs`/`exec`; default = first container. Pod request = sum of containers' requests. Containers start in list order without waiting; ordering needs `initContainers`, or a native sidecar = init container with `restartPolicy: Always` (stable 1.33). Containers list of a live Pod can't be edited: `replace --force` | [05-08](05-application-lifecycle-management/08-multi-container-pods.md) |
| Init containers and sidecars | Regular init: run in order, each must exit 0 before the next; not in READY; no probes. Sidecar = `initContainers` entry with `restartPolicy: Always`: next one waits only until it has **started** (`startupProbe` passed), counted in READY, stops **after** the app, doesn't block a Job. A failing container restarts **alone** (Pod keeps UID and IP), but the Pod is not Ready and leaves Service endpoints until it is back. Sidecars ignore the Pod `restartPolicy`. Failed init: only that one is retried; Pod `Failed` if Pod `restartPolicy: Never`. Statuses `Init:0/2`, `Init:Error`, `Init:CrashLoopBackOff`, `PodInitializing` | [05-09](05-application-lifecycle-management/09-multi-container-design-patterns.md) |
| Autoscalers | HPA: built in (`autoscaling/v2`, kube-controller-manager), changes `replicas`. VPA: add-on, changes Pod `resources`. Cluster Autoscaler / Karpenter: add-ons, react to **unschedulable Pods** (requests), not node usage. HPA (CPU/memory) and VPA need metrics-server. `k scale` starts no rollout; `k set resources` does | [05-10](05-application-lifecycle-management/10-autoscaling-overview.md) |
| HPA | `k autoscale deploy X --cpu=50% --min=1 --max=10` (1.34+; before: `--cpu-percent=50`). `--cpu=50` means 50m. Percent is of the **request**; every container needs one. `desired = ceil(current × metric ÷ target)`, 10% tolerance, checked every 15 s, highest metric wins. Scale-down window 300 s (`behavior.scaleDown.stabilizationWindowSeconds`). `<unknown>` = no metrics-server or no request. v2 stable since 1.23 | [05-11](05-application-lifecycle-management/11-horizontal-pod-autoscaler.md) |
| In-place resize | Beta and on in 1.33, stable in 1.35. `k edit pod X --subresource resize`; editing a Deployment still rolls out. `resizePolicy`: `NotRequired` (default) or `RestartContainer` per resource. `spec` = wanted, `status.containerStatuses[].resources` = actual. `PodResizePending` (`Deferred` = retry, `Infeasible` = never), `PodResizeInProgress`. Memory limit below current usage: waits until usage drops. QoS class can't change | [05-12](05-application-lifecycle-management/12-in-place-pod-resize.md) |
| VPA | Add-on, CRD `autoscaling.k8s.io/v1`, `targetRef`. Recommender → Updater (evicts or resizes) → admission controller (sets new Pods). Deployment template unchanged. `updateMode`: `Off`, `Initial`, `Recreate` (default), `InPlaceOrRecreate` (1.33+), `InPlace` (alpha); `Auto` deprecated. Needs metrics-server; won't evict below 2 replicas by default. Not with HPA on the same metric | [05-13](05-application-lifecycle-management/13-vertical-pod-autoscaler.md) |
| Drain, cordon, uncordon | `drain` = cordon + evict (respects PDBs); blocks on DaemonSet Pods (`--ignore-daemonsets`), bare Pods (`--force`, deleted for good), `emptyDir` (`--delete-emptydir-data`). Static Pods skipped. Cordon taint: `node.kubernetes.io/unschedulable:NoSchedule`, STATUS `SchedulingDisabled`. `uncordon` doesn't move Pods back. Node down without drain: ~50 s to NotReady, +300 s to eviction | [06-01](06-cluster-maintenance/01-os-upgrades-drain-and-cordon.md) |
| kubelet's jobs | Register the node · create Pods bound to it (and static Pods) via CRI · monitor and report status + heartbeat Lease | [02-08](02-core-concepts/08-kubelet.md) |
| kubelet install | **Not deployed by kubeadm** — `kubelet` package on every node (control plane too), systemd service, binary `/usr/bin/kubelet` | [02-08](02-core-concepts/08-kubelet.md) |
| kubelet files (kubeadm) | drop-in `/usr/lib/systemd/system/kubelet.service.d/10-kubeadm.conf` · `/var/lib/kubelet/config.yaml` · `/etc/kubernetes/kubelet.conf` · `/etc/kubernetes/bootstrap-kubelet.conf` · `/var/lib/kubelet/kubeadm-flags.env` · `/etc/default/kubelet` (`/etc/sysconfig/kubelet`) | [02-08](02-core-concepts/08-kubelet.md) |
| kubelet cgroup driver | `cgroupDriver` in `config.yaml`; kubeadm defaults to `systemd`; must match containerd | [02-08](02-core-concepts/08-kubelet.md) |
| Removed kubelet flags on old slides | `--container-runtime`, `--image-pull-progress-deadline`, `--network-plugin`, `--cni-bin-dir`, `--cni-conf-dir` (dockershim era). `--cgroup-driver` and `--container-runtime-endpoint` belong in `config.yaml` | [02-08](02-core-concepts/08-kubelet.md) |
| kube-scheduler | Port 10259; kubeadm flags `--kubeconfig=/etc/kubernetes/scheduler.conf`, `--bind-address=127.0.0.1`, `--leader-elect=true`; settings file via `--config` (`KubeSchedulerConfiguration`). `--address` removed | [02-07](02-core-concepts/07-kube-scheduler.md) |
| API server calls the kubelet (:10250) for | `logs`, `exec`, `attach`, `port-forward` | [02-01](02-core-concepts/01-cluster-architecture.md) |
| Node heartbeat | `Lease` per node in namespace `kube-node-lease`, renewed about every 10 s | [02-01](02-core-concepts/01-cluster-architecture.md) |
| Runtime chain | kubelet → CRI (gRPC) → containerd → containerd-shim-runc-v2 (one per Pod) → runc → kernel | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| runc | Low-level OCI runtime: creates namespaces + cgroups, starts the process, **then exits** | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| CRI sockets | containerd `/run/containerd/containerd.sock` · CRI-O `/var/run/crio/crio.sock` · cri-dockerd `/var/run/cri-dockerd.sock` | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| crictl config | `/etc/crictl.yaml` (`runtime-endpoint`), or `--runtime-endpoint`, or `$CONTAINER_RUNTIME_ENDPOINT` | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| kubelet's runtime socket | `containerRuntimeEndpoint` in `/var/lib/kubelet/config.yaml` | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| containerd namespace used by Kubernetes | `k8s.io` (`ctr -n k8s.io ...`); Docker uses `moby`; `ctr` defaults to `default` | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| CRI introduced | v1.5 (Dec 2016) | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| dockershim | Deprecated v1.20, **removed v1.24**. Docker-built images still run — they are OCI images | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| containerd | Donated to the CNCF by Docker in 2017, graduated 2019 | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| OCI specs | image-spec, runtime-spec (plus distribution-spec for registries) | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| CLIs | `ctr` (containerd, debugging) · `nerdctl` (containerd, Docker-like, general use) · `crictl` (Kubernetes, any CRI runtime, Pod-aware, debugging) | [02-02](02-core-concepts/02-docker-vs-containerd.md) |
| kube-proxy default mode on Linux | `iptables` (others: `nftables`, `ipvs`) | [02-01](02-core-concepts/01-cluster-architecture.md) |
| kube-proxy iptables chains | `KUBE-SERVICES` → `KUBE-SVC-<hash>` (random pick) → `KUBE-SEP-<hash>` (DNAT); NodePorts in `KUBE-NODEPORTS` | [02-01](02-core-concepts/01-cluster-architecture.md) |
| Who routes Pod-to-Pod traffic | The CNI plugin, not kube-proxy | [02-01](02-core-concepts/01-cluster-architecture.md) |
| Service IP | Not on the Pod network; no interface, no process. Allocated from `--service-cluster-ip-range` (kubeadm `10.96.0.0/12`); exists only as rules kube-proxy writes on every node | [02-09](02-core-concepts/09-kube-proxy.md) |
| kube-proxy (kubeadm) | DaemonSet `kube-proxy` in `kube-system`; ConfigMap `kube-proxy` keys `config.conf` + `kubeconfig.conf` at `/var/lib/kube-proxy`; nodeSelector `kubernetes.io/os=linux`; tolerates all taints; `hostNetwork`, privileged | [02-09](02-core-concepts/09-kube-proxy.md) |
| Pod | Smallest object you can create; a single instance of an application. Scale = more Pods, never more copies of a container in one Pod | [02-10](02-core-concepts/10-pods.md) |
| Containers in one Pod share | Lifecycle, node, network namespace (one IP, `localhost`, distinct ports), volumes | [02-10](02-core-concepts/10-pods.md) |
| Native sidecar | `initContainers` entry with `restartPolicy: Always`; stable since v1.33 | [02-10](02-core-concepts/10-pods.md) |
| `kubectl run` | Creates only a Pod, named exactly as given, since v1.18 (older versions created a Deployment) | [02-10](02-core-concepts/10-pods.md) |
| Image with no registry | `nginx` = `docker.io/library/nginx:latest` | [02-10](02-core-concepts/10-pods.md) |
| Manifest fields | `apiVersion`, `kind`, `metadata` on every object; `spec` on most. ConfigMap/Secret use `data`, Role `rules`, RoleBinding `subjects` + `roleRef` | [02-11](02-core-concepts/11-pods-with-yaml.md) |
| YAML indentation | Spaces only, tabs are a parse error; siblings match; children deeper; count does not matter (2 by convention) | [02-11](02-core-concepts/11-pods-with-yaml.md) |
| Must be quoted in label and env values | Numbers and booleans: `"1"`, `"yes"` | [02-11](02-core-concepts/11-pods-with-yaml.md) |
| API versions | `v1` Pod, Service, ConfigMap, Secret, Namespace, SA, PV, PVC · `apps/v1` Deployment, ReplicaSet, DaemonSet, StatefulSet · `batch/v1` Job, CronJob · `networking.k8s.io/v1` Ingress, NetworkPolicy · `rbac.authorization.k8s.io/v1` RBAC · `storage.k8s.io/v1` StorageClass. Check: `kubectl api-resources` | [02-11](02-core-concepts/11-pods-with-yaml.md) |
| `create` vs `apply` vs `replace` | `create -f` errors if it exists · `apply -f` creates or updates · `replace --force -f` deletes and recreates | [02-11](02-core-concepts/11-pods-with-yaml.md) |
| Editable fields of a running Pod | `containers[*].image`, `initContainers[*].image`, `activeDeadlineSeconds`, `tolerations` (add only), labels and annotations. Resources only via `--subresource resize`. Anything else: `kubectl replace --force -f /tmp/kubectl-edit-*.yaml` | [02-11](02-core-concepts/11-pods-with-yaml.md) |
| Pod in a Deployment | Edit the Deployment: any `spec.template` field can change, and a rollout replaces the Pods. Only `spec.selector` is immutable | [02-13](02-core-concepts/13-deployments.md) |
| Object management techniques | Imperative commands (`run`, `create`, `scale`) · imperative object configuration (`create -f`, `replace -f`) · declarative object configuration (`apply -f`) | [02-18](02-core-concepts/18-imperative-vs-declarative.md) |
| What differs | Who picks the operation, and where desired state lives. The API is declarative either way | [02-18](02-core-concepts/18-imperative-vs-declarative.md) |
| After a live edit | `apply` resets fields the file sets and keeps others · `replace` drops everything not in the file | [02-18](02-core-concepts/18-imperative-vs-declarative.md) |
| Deleting with `apply` | Not automatic. Recommended: `kubectl delete -f`. Alternative: `apply -f <dir> --prune` | [02-18](02-core-concepts/18-imperative-vs-declarative.md) |
| Generate YAML | `--dry-run=client -o yaml`: builds without creating | [02-18](02-core-concepts/18-imperative-vs-declarative.md) |
| Discovery commands | `api-resources`: what exists, short names, `apiVersion`, scope · `explain`: fields of an object · `<command> --help`: flags and examples. The first two need the API server | [02-19](02-core-concepts/19-kubectl-explain.md) |
| `explain` output | `-required-` marks fields you must set. `<[]Type>` is a list, written with dashes. `<map[string]string>` is your own key-value pairs | [02-19](02-core-concepts/19-kubectl-explain.md) |
| Search all fields | `kubectl explain pods --recursive \| grep -i <word>` | [02-19](02-core-concepts/19-kubectl-explain.md) |
| Last-applied annotation | `kubectl.kubernetes.io/last-applied-configuration`: JSON copy of the file from the previous `apply`, stored on the live object. Rewritten by every `apply`; untouched by `create`, `run`, `edit`, `scale`, `set` unless `--save-config` | [02-20](02-core-concepts/20-kubectl-apply.md) |
| How `apply` merges | File vs live: **set** what differs · last-applied vs file: **delete** what you removed · only in live: **keep**. Computed by `kubectl` (client-side apply, the default) | [02-20](02-core-concepts/20-kubectl-apply.md) |
| List merging | Primitive lists (`args`, `command`) replaced whole · `containers` merged item by item, keyed by `name` | [02-20](02-core-concepts/20-kubectl-apply.md) |
| Hand a field to `scale` or an HPA | Remove it from the file **and** the annotation (`kubectl apply set-last-applied -f`), or the next apply clears it and `replicas` defaults to 1 | [02-20](02-core-concepts/20-kubectl-apply.md) |
| `metadata.annotations: Too long` | All annotations together max 256 KiB (262144 bytes). Fix: `kubectl apply --server-side -f` | [02-20](02-core-concepts/20-kubectl-apply.md) |
| Server-side apply | `--server-side`: API server merges, ownership per field in `metadata.managedFields` (shown with `--show-managed-fields`); conflict unless `--force-conflicts` | [02-20](02-core-concepts/20-kubectl-apply.md) |
| ReplicaSet vs ReplicationController | RS: `apps/v1`, `spec.selector` required, `matchLabels` and `matchExpressions`. RC: `v1`, selector optional, equality only, legacy | [02-12](02-core-concepts/12-replicasets.md) |
| ReplicaSet selector | Must match `spec.template.metadata.labels` or the API rejects it. Adopts any matching Pods in its namespace | [02-12](02-core-concepts/12-replicasets.md) |
| Template edits on a ReplicaSet | Do not change running Pods; delete them to recreate from the new template | [02-12](02-core-concepts/12-replicasets.md) |
| Scaling | `kubectl scale --replicas=N rs/<name>` or `-f file`; neither updates the file, and a later `apply` reverts it | [02-12](02-core-concepts/12-replicasets.md) |
| Delete without Pods | `kubectl delete rs <name> --cascade=orphan` | [02-12](02-core-concepts/12-replicasets.md) |
| ReplicaSet generator | None. Generate a Deployment, change `kind`, delete `strategy` | [02-12](02-core-concepts/12-replicasets.md) |
| Deployment chain | Deployment → one ReplicaSet per template version → Pods. Old ReplicaSets stay at 0 replicas for rollback | [02-13](02-core-concepts/13-deployments.md) |
| Rollout trigger | Only a change to `spec.template`. Scaling is not a rollout and adds no revision | [02-13](02-core-concepts/13-deployments.md) |
| Strategies | `RollingUpdate` (default) or `Recreate`, which kills all old Pods first. `Recreate` must not have a `rollingUpdate` block | [02-13](02-core-concepts/13-deployments.md) |
| `maxSurge` | Pods allowed above `replicas`; number or %; % rounds **up**; default 25% | [02-13](02-core-concepts/13-deployments.md) |
| `maxUnavailable` | Pods allowed unavailable below `replicas`; number or %; % rounds **down**; default 25%. Cannot both be 0 | [02-13](02-core-concepts/13-deployments.md) |
| `minAvailable` | A PodDisruptionBudget field, not a Deployment field. PDBs do not limit rolling updates | [02-13](02-core-concepts/13-deployments.md) |
| Deployment defaults | `minReadySeconds` 0 · `progressDeadlineSeconds` 600 · `revisionHistoryLimit` 10 · selector immutable | [02-13](02-core-concepts/13-deployments.md) |
| `kubectl get all` | Skips ConfigMaps, Secrets, Ingresses, PVCs and others | [02-13](02-core-concepts/13-deployments.md) |
| Service types | ClusterIP (default, internal) · NodePort (+ same port on every node) · LoadBalancer (+ cloud load balancer) · ExternalName (DNS alias only) | [02-14](02-core-concepts/14-services.md) |
| NodePort fields | `port` required · `targetPort` defaults to `port` · `nodePort` allocated from 30000-32767 (`--service-node-port-range`) if omitted | [02-14](02-core-concepts/14-services.md) |
| Reading the output | `PORT(S)` `80:30008/TCP` = `port:nodePort`. `--tcp=80:8080` = `port:targetPort` | [02-14](02-core-concepts/14-services.md) |
| Service selector | Plain `key: value`, no `matchLabels`. Only Ready Pods in the same namespace receive traffic | [02-14](02-core-concepts/14-services.md) |
| EndpointSlice | `discovery.k8s.io/v1`, label `kubernetes.io/service-name=<svc>`, 100 endpoints per slice by default. `Endpoints` deprecated since v1.33 | [02-14](02-core-concepts/14-services.md) |
| Service generators | `kubectl expose` copies the selector, has no `--node-port`. `kubectl create service` sets selector `app=<service-name>`, has `--node-port` | [02-14](02-core-concepts/14-services.md) |
| ExternalName | `spec.externalName` returns a CNAME from cluster DNS. No ClusterIP, selector, endpoints, proxying or port mapping. DNS names only, not IPs. HTTP Host and TLS names can break | [02-14](02-core-concepts/14-services.md) |
| ClusterIP | Default Service type; internal only. IP from `--service-cluster-ip-range` (kubeadm `10.96.0.0/12`). `kubernetes` Service is usually `10.96.0.1` | [02-15](02-core-concepts/15-services-clusterip.md) |
| Service DNS | `svc` same namespace · `svc.ns` another namespace · `svc.ns.svc.cluster.local` fully qualified. No namespace = Pod's own namespace only | [02-15](02-core-concepts/15-services-clusterip.md) |
| CoreDNS Pods | `kubectl -n kube-system get pods -l k8s-app=kube-dns` | [02-15](02-core-concepts/15-services-clusterip.md) |
| Headless Service | `clusterIP: None`: no IP, no kube-proxy; DNS returns Pod IPs | [02-15](02-core-concepts/15-services-clusterip.md) |
| LoadBalancer Service | NodePort + ClusterIP + an external load balancer created by the cloud-controller-manager; address in `status.loadBalancer.ingress` | [02-16](02-core-concepts/16-services-loadbalancer.md) |
| `EXTERNAL-IP <pending>` | Normal with no cloud integration; the node port still works | [02-16](02-core-concepts/16-services-loadbalancer.md) |
| One entry point for many Services | One `LoadBalancer` per Service; hostname or path routing needs Ingress or Gateway API | [02-16](02-core-concepts/16-services-loadbalancer.md) |
| Initial namespaces | `default` · `kube-system` · `kube-public` · `kube-node-lease`. Avoid the `kube-` prefix | [02-17](02-core-concepts/17-namespaces.md) |
| Cluster-scoped objects | Nodes, PersistentVolumes, StorageClasses, ClusterRoles, Namespaces. List: `kubectl api-resources --namespaced=false` | [02-17](02-core-concepts/17-namespaces.md) |
| Current namespace | `kubectl config set-context --current --namespace=<ns>`. All: `-A` | [02-17](02-core-concepts/17-namespaces.md) |
| StatefulSet Pod DNS | `<pod>.<headless-service>.<namespace>.svc.cluster.local` | [02-17](02-core-concepts/17-namespaces.md) |
| Pod `/etc/resolv.conf` | `search <ns>.svc.cluster.local svc.cluster.local cluster.local`, `ndots:5`; written by the kubelet | [02-17](02-core-concepts/17-namespaces.md) |
| Namespaces and traffic | No network isolation by default; a NetworkPolicy is needed | [02-17](02-core-concepts/17-namespaces.md) |
| ResourceQuota | Exceeding it gives `403 Forbidden`. A CPU or memory quota means new Pods must declare requests or limits. `kubectl describe quota -n <ns>` | [02-17](02-core-concepts/17-namespaces.md) |
| Change kube-proxy settings | Edit ConfigMap `kube-proxy`, then `kubectl -n kube-system rollout restart daemonset kube-proxy` | [02-09](02-core-concepts/09-kube-proxy.md) |
| kube-proxy from scratch | systemd service `kube-proxy --config=<KubeProxyConfiguration file>` | [02-09](02-core-concepts/09-kube-proxy.md) |

## Security

| Fact | Value | Chapter |
|---|---|---|
| Request checks | Authentication (401) → authorization (403) → admission | [07-01](07-security/01-kubernetes-security-primitives.md) |
| Users | No User objects: a name from a credential (client cert CN = user, O = groups). Machines use ServiceAccounts | [07-01](07-security/01-kubernetes-security-primitives.md) |
| Authentication methods | X.509 client certs (`--client-ca-file`), ServiceAccount tokens, OIDC, webhook, static token file (`--token-auth-file`, not production). Basic-auth password file removed in 1.19. LDAP only through OIDC or webhook | [07-01](07-security/01-kubernetes-security-primitives.md) |
| Static token file | `--token-auth-file`, CSV `token,user,uid[,"g1,g2"]`. Tokens never expire; changes need an API server restart. On kubeadm add a volumeMount + hostPath. Basic-auth (`--basic-auth-file`) removed in 1.19 | [07-02](07-security/02-authentication.md) |
| No credential vs bad credential | None = `system:anonymous` → 403 from authorization; wrong or expired = 401 | [07-02](07-security/02-authentication.md) |
| Symmetric vs asymmetric | Symmetric: one key, fast, encrypts the data. Asymmetric: key pair; public key encrypts for the owner, private key **signs**. TLS 1.3 agrees the session key by Diffie-Hellman; the server's private key signs the handshake | [07-03](07-security/03-tls-basics.md) |
| Certificate fields | Subject (CN, O), **SAN** (names browsers check; CN ignored), Issuer, Validity, public key, issuer's signature. `openssl x509 -in f.crt -text -noout` | [07-03](07-security/03-tls-basics.md) |
| Trust chain | Root CA (in the trust store) → intermediate → leaf. Self-signed = issuer is itself. Public CAs check domain control (HTTP token, DNS TXT, email) | [07-03](07-security/03-tls-basics.md) |
| File names | `key` in the name = private key; `.crt`/`.pem` = certificate; `.pem` is only the encoding: read the `-----BEGIN ...` line | [07-03](07-security/03-tls-basics.md) |
| mTLS in Kubernetes | Components and users authenticate with **client certificates**; CN = user, O = group | [07-03](07-security/03-tls-basics.md) |
| kubeadm CAs | Cluster CA `pki/ca.crt/.key` · etcd CA `pki/etcd/ca.crt/.key` · front proxy CA `pki/front-proxy-ca.crt/.key`. CAs 10 years, leaf certs 1 year | [07-04](07-security/04-tls-in-kubernetes.md) |
| Serving certs | API server `pki/apiserver.crt` · etcd `pki/etcd/server.crt` (+ `peer.crt`) · kubelet `/var/lib/kubelet/pki/kubelet.crt` (self-signed by default) | [07-04](07-security/04-tls-in-kubernetes.md) |
| API server as a client | to etcd `pki/apiserver-etcd-client.crt` (etcd CA) · to kubelets `pki/apiserver-kubelet-client.crt` | [07-04](07-security/04-tls-in-kubernetes.md) |
| Component client certs | Embedded in `/etc/kubernetes/{admin,super-admin,scheduler,controller-manager}.conf`; kubelet: `kubelet.conf` → `/var/lib/kubelet/pki/kubelet-client-current.pem` (rotates). kube-proxy: ServiceAccount token, no cert | [07-04](07-security/04-tls-in-kubernetes.md) |
| Identities | admin.conf `CN=kubernetes-admin, O=kubeadm:cluster-admins` · super-admin.conf `O=system:masters` (bypasses RBAC) · kubelet `system:node:<name>`/`system:nodes` · `system:kube-scheduler`, `system:kube-controller-manager` | [07-04](07-security/04-tls-in-kubernetes.md) |
| API server cert flags | `--tls-cert-file`, `--tls-private-key-file`, `--client-ca-file`, `--etcd-cafile/certfile/keyfile`, `--kubelet-client-certificate/key`. ServiceAccount tokens: `sa.key` signs, `sa.pub` verifies | [07-04](07-security/04-tls-in-kubernetes.md) |
| Certificate subjects | User = CN, groups = **O** (not OU). Scheduler `CN=system:kube-scheduler` · controller manager `CN=system:kube-controller-manager` · kube-proxy `CN=system:kube-proxy` · kubelet `CN=system:node:<node>/O=system:nodes` | [07-05](07-security/05-generating-certificates.md) |
| Who signs | Requester keeps the key and sends only the CSR; the holder of `ca.key` signs. In-cluster CA = kube-controller-manager (`--cluster-signing-cert-file`/`--cluster-signing-key-file`) via the Certificates API | [07-05](07-security/05-generating-certificates.md) |
| openssl gotchas | CA: `req -x509 ... -days 3650` (adds CA:TRUE); `x509 -req -signkey` makes no CA:TRUE and lasts 30 days. SANs need a config file (`-config` for the CSR, `-extfile -extensions` when signing). Server cert: `extendedKeyUsage = serverAuth` | [07-05](07-security/05-generating-certificates.md) |
| etcd certs per member | Server cert (2379, clients) + peer cert (2380, other members), each with that member's hostname/IP | [07-05](07-security/05-generating-certificates.md) |
| Certificate check order | Subject (CN/O) → SANs → Issuer → Not After → Extended Key Usage. Issuer `kubernetes` = cluster CA, `etcd-ca` = etcd CA | [07-06](07-security/06-viewing-certificate-details.md) |
| TLS errors | `expired` → Not After · `unknown authority`/`bad certificate` → wrong CA flag or signer · `valid for X, not Y` → SANs · `no such file` → path or missing volumeMount | [07-06](07-security/06-viewing-certificate-details.md) |
| Logs when the API server is down | `crictl ps -a` + `crictl logs <id>` (the component container, not the pause one) · `/var/log/pods/` · systemd components: `journalctl -u <unit>` | [07-06](07-security/06-viewing-certificate-details.md) |
| CertificateSigningRequest | `certificates.k8s.io/v1`; `request: $(base64 -w0 x.csr)` (one line), `signerName: kubernetes.io/kube-apiserver-client`, `usages: [client auth]`, `expirationSeconds` ≥ 600. `k certificate approve/deny`; cert in `.status.certificate` (base64). Approved/denied objects deleted after 1 h, pending after 24 h | [07-07](07-security/07-certificates-api.md) |
| Who signs CSRs | kube-controller-manager: `csrsigning` signs approved CSRs with `--cluster-signing-cert-file`/`--cluster-signing-key-file` (`pki/ca.crt`/`ca.key`); `csrapproving` auto-approves only kubelet bootstrap CSRs, never users | [07-07](07-security/07-certificates-api.md) |
| Kubeconfig lookup | `--kubeconfig` > `KUBECONFIG` (colon-separated, merged) > `~/.kube/config`. kubeadm admin: `/etc/kubernetes/admin.conf` | [07-08](07-security/08-kubeconfig.md) |
| Kubeconfig layout | `clusters` (server, CA) · `users` (cert+key, token, exec) · `contexts` (cluster + user + optional `namespace`) · top-level `current-context`. `-data` fields = base64 inline; file paths should be absolute | [07-08](07-security/08-kubeconfig.md) |
| kubectx / kubens | Not installed on the exam machine: use `k config use-context` and `k config set-context --current --namespace` | [07-18](07-security/18-kubectx-and-kubens.md) |
| Context commands | `use-context` (persistent) vs `--context` (one command); `set-context --current --namespace=x`; `--embed-certs=true` inlines files | [07-08](07-security/08-kubeconfig.md) |
| API paths | Core group `/api/v1` (`apiVersion: v1`, RBAC `apiGroups: [""]`); named groups `/apis/<group>/<version>` (`apps/v1` → `["apps"]`). Non-resource: `/version`, `/livez`, `/readyz`, `/healthz` (deprecated), `/metrics`, `/openapi/v2,v3`, `/logs` | [07-09](07-security/09-api-groups.md) |
| Anonymous access | `/version`, `/livez`, `/readyz`, `/healthz` via ClusterRole `system:public-info-viewer`; anything else → 403 as `system:anonymous` | [07-09](07-security/09-api-groups.md) |
| Verbs | GET one = `get`, GET many = `list`, `?watch` = `watch`, POST = `create`, PUT = `update`, PATCH = `patch`, DELETE = `delete`/`deletecollection`. Subresources: `pods/log`, `pods/exec`, `deployments/scale` | [07-09](07-security/09-api-groups.md) |
| kubectl proxy | `127.0.0.1:8001`, plain HTTP, forwards with your kubeconfig identity. Not kube-proxy | [07-09](07-security/09-api-groups.md) |
| Authorization chain | Each mode: allow (stop) · deny (stop, only Webhook/AlwaysDeny) · no opinion (next). All no opinion → 403. One allow is enough. RBAC never denies. Default with no flag: AlwaysAllow | [07-10](07-security/10-authorization.md) |
| Groups | From the credential, not objects: cert `O=`, token file 4th column, OIDC `--oidc-groups-claim`; SAs get `system:serviceaccounts[:<ns>]`. `system:masters` skips authorization | [07-10](07-security/10-authorization.md) |
| ABAC | `--authorization-mode=ABAC --authorization-policy-file=<jsonl>`; one `Policy` per line (`apiVersion: abac.authorization.kubernetes.io/v1beta1`); no verbs, only `readonly`; restart to reload | [07-10](07-security/10-authorization.md) |
| RBAC rule | `apiGroups` (`""` core) + `resources` (lowercase plural, `pods/log`) + `verbs`; optional `resourceNames` (not for `create`; `list`/`watch` only with a name field selector). Rules only add; any matching rule allows | [07-11](07-security/11-rbac.md) |
| RoleBinding | Same namespace as the Role; `roleRef` immutable (delete + recreate); subjects `User`/`Group` (apiGroup `rbac.authorization.k8s.io`) or `ServiceAccount` (+ `namespace`) | [07-11](07-security/11-rbac.md) |
| kubectl verbs | `get pods` = list · `get pod x` = get · `-w` = watch · `logs` = get `pods/log` · `exec` = create `pods/exec` · `edit` = get + patch | [07-11](07-security/11-rbac.md) |
| Scope | Cluster-scoped: nodes, PVs, storageclasses, namespaces, clusterroles/bindings, CSRs, priorityclasses. PVC and Role are namespaced. `k api-resources --namespaced=false` | [07-12](07-security/12-cluster-roles.md) |
| Binding combos | Role+RoleBinding = one ns · ClusterRole+RoleBinding = binding's ns only · ClusterRole+ClusterRoleBinding = cluster-scoped + all ns · Role+ClusterRoleBinding impossible | [07-12](07-security/12-cluster-roles.md) |
| Built-in ClusterRoles | `cluster-admin` (all) · `admin` (ns, incl. Roles) · `edit` (no Roles) · `view` (no Secrets, no Roles). kubeadm admins: ClusterRoleBindings `cluster-admin` → `system:masters`, `kubeadm:cluster-admins` | [07-12](07-security/12-cluster-roles.md) |
| ServiceAccount identity | User `system:serviceaccount:<ns>:<name>`, groups `system:serviceaccounts`, `system:serviceaccounts:<ns>`. RBAC flag `--serviceaccount=<ns>:<name>` | [07-13](07-security/13-service-accounts.md) |
| Default ServiceAccount | `default` in every namespace; used when `serviceAccountName` is omitted; no permissions. `serviceAccountName` is immutable on a Pod | [07-13](07-security/13-service-accounts.md) |
| SA token in a Pod | Projected volume `kube-api-access-*` at `/var/run/secrets/kubernetes.io/serviceaccount/` (`token`, `ca.crt`, `namespace`); ~1 h (`3607` s), refreshed at 80%, dies with the Pod. `automountServiceAccountToken: false` on SA or Pod (Pod wins) | [07-13](07-security/13-service-accounts.md) |
| SA tokens by hand | `k create token <sa> --duration 2h` (stored nowhere). Long-lived: Secret `type: kubernetes.io/service-account-token` + annotation `kubernetes.io/service-account.name`. No auto Secrets since 1.24 | [07-13](07-security/13-service-accounts.md) |
| Image name defaults | No host = `docker.io`, no path = `library/`, no tag = `latest`. `nginx` = `docker.io/library/nginx:latest`. Digest `@sha256:` wins over tag | [07-14](07-security/14-image-security.md) |
| imagePullPolicy default | No tag or `:latest` → `Always`; other tag or digest → `IfNotPresent`. Set at creation, not updated later | [07-14](07-security/14-image-security.md) |
| Private registry | `k create secret docker-registry` → type `kubernetes.io/dockerconfigjson`, key `.dockerconfigjson`; Pod `spec.imagePullSecrets` (same namespace), or on the ServiceAccount (copied at Pod creation). Node-level alternatives: kubelet credential provider, containerd config | [07-14](07-security/14-image-security.md) |
| Container isolation | A container = a host process in Linux namespaces (PID, net, mount, UTS, IPC, user) + cgroups. Linux namespaces ≠ Kubernetes namespaces. Root in a container is UID 0 on the host (no user namespaces by default) | [07-15](07-security/15-docker-security.md) |
| Default capabilities (containerd/Docker) | 14: CHOWN, DAC_OVERRIDE, FOWNER, FSETID, KILL, SETGID, SETUID, SETPCAP, SETFCAP, NET_BIND_SERVICE, NET_RAW, SYS_CHROOT, MKNOD, AUDIT_WRITE. Not SYS_ADMIN, NET_ADMIN, SYS_TIME. Names without `CAP_`. Privileged = all + host devices | [07-15](07-security/15-docker-security.md) |
| securityContext levels | Pod and container: `runAsUser`, `runAsGroup`, `runAsNonRoot`, seccomp/SELinux/AppArmor (container wins). Pod only: `fsGroup`, `supplementalGroups`, `sysctls`. Container only: `capabilities`, `privileged`, `allowPrivilegeEscalation`, `readOnlyRootFilesystem` | [07-16](07-security/16-security-contexts.md) |
| Pod Security Admission | Namespace label `pod-security.kubernetes.io/<enforce\|audit\|warn>=<privileged\|baseline\|restricted>`. Restricted needs runAsNonRoot, no privilege escalation, drop ALL, seccomp RuntimeDefault | [07-16](07-security/16-security-contexts.md) |
| CRD | `apiextensions.k8s.io/v1`, cluster-scoped. `metadata.name` = `<plural>.<group>`; `scope` Namespaced/Cluster; `names` kind/singular/plural/shortNames; `versions[]` served, exactly one `storage: true`, `schema.openAPIV3Schema` required. Unknown fields pruned. Deleting a CRD deletes all its objects | [07-19](07-security/19-custom-resource-definitions.md) |
| Custom resource | `apiVersion: <group>/<version>`. "no matches for kind" = CRD missing. No controller = stored only. Controllers watch through the API server, not etcd | [07-19](07-security/19-custom-resource-definitions.md) |
| Controllers | Watch via the API server (informer) → queue → reconcile spec vs actual (idempotent, level-based) → write status. Run as Deployment + ServiceAccount + ClusterRole; Lease for leader election. ownerReferences = cascade delete; finalizers = cleanup before delete (stuck Terminating if the controller is gone) | [07-20](07-security/20-custom-controllers.md) |
| Operators | CRDs + controller for one app, installed by Helm (CRD flag: `crds.enabled`/`installCRDs`), a release manifest, or OLM (`Subscription`, `InstallPlan`, `ClusterServiceVersion`: `k get csv`). Verify: CRDs → controller Pods → a test CR's status | [07-21](07-security/21-operator-framework.md) |
| Authorization modes | `--authorization-mode`: Node, RBAC, ABAC, Webhook, AlwaysAllow/AlwaysDeny. kubeadm: `Node,RBAC`. First mode to allow or deny decides | [07-01](07-security/01-kubernetes-security-primitives.md) |
| NetworkPolicy model | Selected Pods become isolated per direction in `policyTypes`; rules only allow; policies union; both sender egress and receiver ingress must allow. No `policyTypes` = Ingress always + Egress if `egress:` exists. Node → Pod always allowed | [07-17](07-security/17-network-policies.md) |
| NetworkPolicy lists | Rules (items under `ingress`/`egress`) OR · entries in `from`/`to` OR · entries in `ports` OR · `from` AND `ports` in one rule · `namespaceSelector`+`podSelector` in one item AND, separate items OR. Omitted `from`/`ports` = any | [07-17](07-security/17-network-policies.md) |
| NetworkPolicy gotchas | Ports are the Pod's (targetPort), not the Service's. Egress deny blocks DNS: allow UDP+TCP 53 to `k8s-app=kube-dns` in kube-system. Namespace by name: label `kubernetes.io/metadata.name`. `endPort` for ranges. L3/L4 only: paths are Ingress/Gateway API | [07-17](07-security/17-network-policies.md) |
| NetworkPolicy default | All Pods can reach all Pods; policies need a CNI that enforces them (Calico, Cilium; not Flannel) | [07-01](07-security/01-kubernetes-security-primitives.md) |

## Storage

| Fact | Value | Chapter |
|---|---|---|
| Container filesystem | Read-only image layers (shared) + a writable layer per container (copy-on-write). Docker: kept across stop, deleted on `rm`. Kubernetes: a container restart = new container = writable layer lost | [08-01](08-storage/01-docker-storage.md) |
| Volume vs bind mount | Volume: by name, Docker-managed at `/var/lib/docker/volumes/<name>/_data`, pre-populated from the image. Bind: any absolute host path, hides the image's files. Kubernetes analogues: PV/PVC and `hostPath`; tmpfs ≈ `emptyDir` (medium: Memory) | [08-01](08-storage/01-docker-storage.md) |
| Storage drivers | overlay2 (classic default); containerd image store default on new Docker 29+ installs; aufs and legacy overlay removed in 24.0, devicemapper in 25.0. `docker info` shows it | [08-01](08-storage/01-docker-storage.md) |
| Storage driver vs volume driver | Storage driver: a container's layers. Volume driver: volumes outside it (`local` by default). Kubernetes equivalent of a volume driver: a CSI driver | [08-01](08-storage/01-docker-storage.md) |
| Extension interfaces | CRI: kubelet → runtime (`/run/containerd/containerd.sock`) · CNI: runtime → network plugin (`/etc/cni/net.d`, `/opt/cni/bin`) · CSI: sidecars and kubelet → storage driver (`/var/lib/kubelet/plugins`) | [08-02](08-storage/02-container-storage-interface.md) |
| Volume lifetimes | `emptyDir`: the Pod's (survives container restarts) · `hostPath`: the node's, different on every node · `nfs`, PVC: outlive Pod and node | [08-03](08-storage/03-volumes.md) |
| Volume fields | `volumes` (Pod) + `volumeMounts` (container), linked by `name`. `configMap.name` but `secret.secretName`; `persistentVolumeClaim.claimName`; `emptyDir.medium: Memory`, `sizeLimit` (exceeding it evicts the Pod) | [08-03](08-storage/03-volumes.md) |
| hostPath `type` | `""` no check · `Directory`, `File` must exist · `DirectoryOrCreate`, `FileOrCreate` created. `local` volumes: PersistentVolume only, `nodeAffinity` required | [08-03](08-storage/03-volumes.md) |
| PersistentVolume | Cluster-scoped, binds 1:1 to a claim (which gets the whole PV). Match on class, access mode, size. Manual PV default policy `Retain`, dynamic `Delete` | [08-04](08-storage/04-persistent-volumes.md) |
| Access modes | RWO one node · ROX many nodes read · RWX many nodes write · RWOP one Pod (CSI only). "Once" = node, not Pod. Doesn't make a mount read-only | [08-04](08-storage/04-persistent-volumes.md) |
| PV status | `Available` → `Bound` → `Released` (claim deleted, `Retain`) → reuse by removing `spec.claimRef`. `Failed` = cleanup failed (`Delete` on `hostPath` outside `/tmp`) | [08-04](08-storage/04-persistent-volumes.md) |
| PVC matching | PV must be `Available`, size ≥ request, offer the access modes, same `storageClassName` and `volumeMode`, match the selector. Smallest match wins and the claim gets all of it | [08-05](08-storage/05-persistent-volume-claims.md) |
| PVC `storageClassName` | Name = that class · `""` = PVs with no class, never creates one · omitted = the default class if there is one | [08-05](08-storage/05-persistent-volume-claims.md) |
| PVC delete and resize | In use by a Pod → stays `Terminating` until the Pod is gone. Only change allowed: a larger size, if the StorageClass has `allowVolumeExpansion: true` | [08-05](08-storage/05-persistent-volume-claims.md) |
| StorageClass | `storage.k8s.io/v1`, cluster-scoped, **no `spec`**: `provisioner`, `parameters`, `reclaimPolicy` (default `Delete`), `volumeBindingMode` (default `Immediate`), `allowVolumeExpansion`. The first four are immutable | [08-06](08-storage/06-storage-classes.md) |
| `WaitForFirstConsumer` | Claim stays `Pending` until a Pod uses it: normal. Avoid `nodeName` in that Pod | [08-06](08-storage/06-storage-classes.md) |
| Default StorageClass | Annotation `storageclass.kubernetes.io/is-default-class: "true"`. Provisioner `kubernetes.io/no-provisioner` = you write the PVs (`local`) | [08-06](08-storage/06-storage-classes.md) |
| CSI driver parts | Controller Deployment (create, attach) + node DaemonSet (mount). `CreateVolume` → `ControllerPublishVolume` (attach) → `NodeStageVolume` → `NodePublishVolume` (mount) | [08-02](08-storage/02-container-storage-interface.md) |
| Volume failures | PVC `Pending` → StorageClass provisioner or `WaitForFirstConsumer` · `FailedAttachVolume` → `k get volumeattachments` · `FailedMount` → driver's DaemonSet Pod on that node | [08-02](08-storage/02-container-storage-interface.md) |
| Node storage paths | containerd layers `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/`; Pod volumes `/var/lib/kubelet/pods/<uid>/volumes/`; `crictl imagefsinfo` | [08-01](08-storage/01-docker-storage.md) |

## Networking

| Fact | Value | Chapter |
|---|---|---|
| Node network lookups | Address `ip -br addr` · MAC `ip link show eth0` · default gateway `ip route` · path to an IP `ip route get <ip>` | [09-01](09-networking/01-switching-and-routing.md) |
| Routing | Same network: direct. Other network: route via a gateway **in your own network**. Most specific route wins, `default` last. The other side needs a route back | [09-01](09-networking/01-switching-and-routing.md) |
| IP forwarding | `net.ipv4.ip_forward = 1` in `/etc/sysctl.d/k8s.conf`, then `sysctl --system`. Off by default | [09-01](09-networking/01-switching-and-routing.md) |
| Ping symptoms | `Network is unreachable` = no route on this host. Silence = no route back, no forwarding, or a firewall | [09-01](09-networking/01-switching-and-routing.md) |
| Name resolution files | `/etc/nsswitch.conf` (`hosts: files dns`) → `/etc/hosts` first → `/etc/resolv.conf` (`nameserver`, `search`, `options ndots`) | [09-02](09-networking/02-dns-basics.md) |
| DNS errors | `NXDOMAIN`, `Name or service not known` = wrong name. `Temporary failure`, timeout = server not answering | [09-02](09-networking/02-dns-basics.md) |
| DNS tools | `getent`, `ping` read `/etc/hosts`; `nslookup`, `dig` don't. `dig` needs `+search` for short names | [09-02](09-networking/02-dns-basics.md) |
| DNS records | A IPv4 · AAAA IPv6 · CNAME alias to one name (`ExternalName` Service) · SRV port + host | [09-02](09-networking/02-dns-basics.md) |
| Pod DNS | Nameserver = `kube-dns` Service, usually `10.96.0.10`; `ndots:5` tries the search list first; a trailing dot skips it. Extra hosts: `spec.hostAliases` | [09-02](09-networking/02-dns-basics.md) |
| CoreDNS objects | Deployment and ConfigMap `coredns`, Service `kube-dns`, label `k8s-app=kube-dns`, all in `kube-system`. Corefile = the ConfigMap | [09-03](09-networking/03-coredns-basics.md) |
| Corefile | `zone:port { plugins }`. `kubernetes` = cluster names, `forward` = everything else, `fallthrough` = pass on unknown names. Line order doesn't matter. Extra domain: second block with `forward . <ip>` | [09-03](09-networking/03-coredns-basics.md) |
| Pod network pieces | One network namespace per Pod · veth pair (`eth0` in the Pod, `veth...` on the node) · bridge `cni0` (Flannel). Pod namespaces: `ip netns`, `cni-<uuid>` | [09-04](09-networking/04-network-namespaces.md) |
| NAT | SNAT/MASQUERADE changes the source, going out (`POSTROUTING`). DNAT changes the destination, coming in (`PREROUTING`): NodePort, `docker -p`, port forwarding | [09-04](09-networking/04-network-namespaces.md) |
| Look inside a container's network | On the node: `crictl inspect <id>` for the pid, then `nsenter -t <pid> -n ip addr`. `eth0@if7` = its other end is the node's interface number 7 | [09-05](09-networking/05-docker-networking.md) |
| Host network | `hostNetwork: true` = no namespace of its own, uses the node's ports: one Pod per port per node | [09-05](09-networking/05-docker-networking.md) |
| CNI | Runtime creates the namespace, then runs the plugin (`ADD`/`DEL`), which does cable, address, routes. Config `/etc/cni/net.d/` (first file by name wins), programs `/opt/cni/bin/`. The kubelet isn't involved | [09-06](09-networking/06-container-network-interface.md) |
| CNI configuration file | `type` = program to run, `ipam.type` = program that picks addresses, `ipam.subnet` = range. Calico: range is in its IP pool; log in `/var/log/calico/cni/cni.log`. Flannel: ConfigMap `kube-flannel-cfg` | [09-06](09-networking/06-container-network-interface.md) |
| No CNI installed | Nodes `NotReady` (`cni plugin not initialized`), CoreDNS `Pending`; control-plane Pods still run (host network) | [09-06](09-networking/06-container-network-interface.md) |
| Kubernetes network model | Every Pod has a unique address · Pods reach Pods on any node without NAT · a node reaches its own Pods | [09-06](09-networking/06-container-network-interface.md) |
| Port checks | On the node `sudo ss -tlnp`; from another `nc -zv -w 2 <ip> <port>`. Refused = nothing listening, timed out = firewall. Scheduler and controller manager listen on `127.0.0.1` only | [09-07](09-networking/07-cluster-node-networking.md) |
| `logs`/`exec` fail, `get` works | API server can't reach that node's kubelet on 10250 | [09-07](09-networking/07-cluster-node-networking.md) |
| Pod to Pod across nodes | Each node has a slice (`/24`, Calico `/26` blocks) and a route to every other node's slice, directly or through a tunnel (`flannel.1`, `vxlan.calico`). Never NAT | [09-08](09-networking/08-pod-networking.md) |
| Pod range | `--cluster-cidr` of the controller manager = `kubeadm init --pod-network-cidr`; per node `.spec.podCIDR` (Calico uses its own pool) | [09-08](09-networking/08-pod-networking.md) |
| Which layer is broken | Test Pod IP → Service IP → name. First failure: CNI → kube-proxy/endpoints → CoreDNS | [09-08](09-networking/08-pod-networking.md) |
| Subnet sizes | `/16` 65,536 · `/24` 256 · `/26` 64 addresses (blocks at 0, 64, 128, 192). `10.96.0.0/12` ends at `10.111.255.255` | [09-01](09-networking/01-switching-and-routing.md) |
| IPAM | `host-local`: one file per used address in `/var/lib/cni/networks/<name>/`, range per node (`/24` from the controller manager, `--node-cidr-mask-size`). Calico: `/26` blocks. 110 Pods per node by default | [09-09](09-networking/09-ipam.md) |
| `no IP addresses available in range set` | Node's range is full, or leftover files in `/var/lib/cni/networks/` | [09-09](09-networking/09-ipam.md) |
| How a Service works | API server assigns the IP, kube-proxy writes the same kernel rules on every node (DNAT to a ready Pod). Nothing listens on the IP: no `ping` | [09-10](09-networking/10-service-networking.md) |
| Service range | `--service-cluster-ip-range` (API server), kubeadm `10.96.0.0/12`. Pod range: `--cluster-cidr` (controller manager) | [09-10](09-networking/10-service-networking.md) |
| Service fails | No endpoints → selector or readiness. Endpoints → `targetPort`. New Services fail, old work → kube-proxy down | [09-10](09-networking/10-service-networking.md) |
| kube-proxy modes | `iptables` default, `nftables` successor, `ipvs` deprecated (1.35), `userspace` removed | [09-10](09-networking/10-service-networking.md) |
| Pod DNS record | `<ip-with-dashes>.<namespace>.pod.cluster.local`, e.g. `10-244-2-5.apps.pod.cluster.local`. The Pod's own name isn't in DNS | [09-11](09-networking/11-cluster-dns.md) |
| Testing names | `busybox:1.28`: newer `nslookup` gives a false `NXDOMAIN` for `svc.ns`. First test: `kubernetes.default` | [09-11](09-networking/11-cluster-dns.md) |
| `dnsPolicy` | `ClusterFirst` is the default; `Default` = the node's DNS; `ClusterFirstWithHostNet` for `hostNetwork` Pods | [09-11](09-networking/11-cluster-dns.md) |
| DNS address of Pods | Kubelet: `clusterDNS`, `clusterDomain` in `/var/lib/kubelet/config.yaml`. Written into a Pod when it's created | [09-03](09-networking/03-coredns-basics.md) |
| Corefile changes | Second domain: add it to the `kubernetes` line. Fixed name: `hosts { ... fallthrough }`. `proxy` and `upstream` no longer exist and stop CoreDNS | [09-03](09-networking/03-coredns-basics.md) |

## Cluster defaults (kubeadm)

| Fact | Value |
|---|---|
| Service CIDR | `10.96.0.0/12` |
| Cluster DNS Service IP | `10.96.0.10` (the `kube-dns` Service, backed by CoreDNS) |
| Cluster domain | `cluster.local` |
| Leaf certificate validity | 1 year. `kubeadm upgrade` renews them; `kubeadm certs check-expiration` shows them |
| CA certificate validity | 10 years |

## Version skew and upgrades

| Rule | Value |
|---|---|
| Upgrade step | One minor version at a time (1.33 → 1.34, never 1.33 → 1.35) |
| Order | Control plane first (`kubeadm upgrade apply` on the first, `kubeadm upgrade node` on the rest), then each worker: drain → upgrade kubeadm → `kubeadm upgrade node` → upgrade kubelet + kubectl → restart kubelet → uncordon |
| kubelet vs API server | kubelet may be up to 3 minor versions **older**, never newer |
| Controller manager / scheduler vs API server | Up to 1 minor older, never newer |
| kubectl vs API server | Within 1 minor, either direction |
| kube-proxy vs API server | Up to 3 minor older, never newer (and within 3 of its node's kubelet) |
| HA API servers | Within 1 minor of each other. Upgrade control plane nodes one at a time |
| Package repository | `/etc/apt/sources.list.d/kubernetes.list`, one per minor: `https://pkgs.k8s.io/core:/stable:/v1.37/deb/`. Switch it before upgrading. Package versions look like `1.37.3-1.1`; `apt-cache madison kubeadm` lists them |
| What kubeadm upgrades | `upgrade apply`: control plane static Pods, stacked etcd, CoreDNS, kube-proxy, certificates. **Not** the kubelet or kubectl (apt, then `daemon-reload` + `restart kubelet`). `upgrade node`: other control planes; on workers only the kubelet config. Backups in `/etc/kubernetes/tmp/` |
| Releases | `vMAJOR.MINOR.PATCH`. Minor about 3 times a year, patch about monthly. 3 newest minors supported, about 1 year of patches each. etcd and CoreDNS have their own versions. `k get nodes` VERSION = kubelet |
| Alpha / beta / GA | Pre-release builds (`v1.33.0-rc.0`) ≠ feature stage ≠ API version (`v1beta1`). Alpha features off (`--feature-gates`); beta features usually on; beta **APIs** off by default since 1.24 (`--runtime-config`); GA always on |

## etcd

| Fact | Value | Chapter |
|---|---|---|
| What it is | Distributed, reliable key-value store; Raft consensus; written in Go | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| Ports | 2379 client · 2380 peer (member to member) | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| Quorum | `floor(n/2)+1` — 3 members tolerate 1 failure, 5 tolerate 2; use odd counts | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| Writes | Only the leader accepts them; committed once a quorum stores them; no quorum = no writes | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| Binaries | `etcd` server · `etcdctl` client (needs a running server) · `etcdutl` offline tool (data dir and snapshot files) | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| v2 vs v3 commands | `set`/`get`/`rm` vs `put`/`get`/`del`/`txn`; version: `etcdctl --version` vs `etcdctl version` | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| `ETCDCTL_API` default | v2 before etcd v3.4, **v3 from v3.4**. Kubernetes uses only the v3 API | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| `etcdctl snapshot restore` | Deprecated v3.5, **removed v3.6** → `etcdutl snapshot restore` | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| etcd version kubeadm deploys | 3.7 for Kubernetes v1.35 and later | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| `resourceVersion` | Comes from the etcd revision of the object's last write; drives `409 Conflict` | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| API server compaction of old revisions | Every 5 min (`--etcd-compaction-interval`) | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| History | Created at CoreOS 2013 · v3 API in v3.0 (Jun 2016) · CNCF incubating Dec 2018 · graduated Nov 2020 | [02-03](02-core-concepts/03-etcd-for-beginners.md) |
| How etcd runs | kubeadm: static Pod `etcd-<node>` in `kube-system`, manifest `/etc/kubernetes/manifests/etcd.yaml`. From scratch: systemd `etcd.service` | [02-04](02-core-concepts/04-etcd-in-kubernetes.md) |
| etcd flags to read from the manifest | `--data-dir`, `--listen-client-urls`, `--advertise-client-urls`, `--cert-file`, `--key-file`, `--trusted-ca-file`, `--initial-cluster` | [02-04](02-core-concepts/04-etcd-in-kubernetes.md) |
| Listen vs advertise | listen = addresses etcd binds to; advertise = address published for others to use | [02-04](02-core-concepts/04-etcd-in-kubernetes.md) |
| API server → etcd flags | `--etcd-servers`, `--etcd-cafile` (`pki/etcd/ca.crt`), `--etcd-certfile`/`--etcd-keyfile` (`pki/apiserver-etcd-client.crt/.key`) | [02-04](02-core-concepts/04-etcd-in-kubernetes.md) |
| Key layout | `/registry/<resource>/<namespace>/<name>`; cluster-scoped `/registry/<resource>/<name>`; nodes `/registry/minions/<name>`; non-core groups `/registry/<group>/<resource>/...` | [02-04](02-core-concepts/04-etcd-in-kubernetes.md) |
| Value encoding | protobuf. Secrets are unencrypted in etcd unless encryption at rest is configured | [02-04](02-core-concepts/04-etcd-in-kubernetes.md) |
| HA topologies | Stacked (kubeadm default; one member per control plane node, API server uses its local member) vs external (dedicated etcd hosts). One member per machine | [02-04](02-core-concepts/04-etcd-in-kubernetes.md) |

## etcd backup and restore

```bash
ETCDCTL_API=3 etcdctl snapshot save /path/snap.db \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key
```

The cert paths are in `/etc/kubernetes/manifests/etcd.yaml` (`--trusted-ca-file`, `--cert-file`, `--key-file`) — read them from there instead of memorizing. `snapshot save` stays in `etcdctl` because it needs the running server. **Restore is `etcdutl snapshot restore`** on etcd v3.6 and later (what current kubeadm deploys).

Restore on kubeadm ([06-04](06-cluster-maintenance/04-backup-and-restore-methods.md)):

```bash
etcdutl snapshot restore /opt/backup/etcd-snapshot.db --data-dir /var/lib/etcd-from-backup
vi /etc/kubernetes/manifests/etcd.yaml     # volume etcd-data: hostPath.path -> /var/lib/etcd-from-backup
```

| Rule | Value |
|---|---|
| What to change | Only the `hostPath` of volume `etcd-data`; the container's `--data-dir` stays `/var/lib/etcd` |
| Verify a snapshot | `etcdutl snapshot status file.db -w table` (`etcdctl snapshot status` removed in 3.6, like `etcdutl backup`) |
| Safe order | Stop API servers (move `kube-apiserver.yaml` out of manifests) → restore → start them. Update `etcd.local.dataDir` in the `kubeadm-config` ConfigMap |
| `k get all` | Workload kinds and Services only: misses ConfigMaps, Secrets, PVCs, Ingress, RBAC, CRDs |
| Volume data | Not in etcd or manifests: storage snapshots, CSI `VolumeSnapshot`, Velero |
