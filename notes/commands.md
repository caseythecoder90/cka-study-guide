# Commands reference

> Every `kubectl`, `kubeadm`, `etcdctl`, `crictl`, `systemctl` and shell command from the course and its labs, collected in one page to `Ctrl+F`. The CKA is hands-on — this is exam material, not supporting material. For focused per-topic files see [`commands/`](commands/).

## How to use this file

- `Ctrl+F` for the tool or resource (`etcdctl snapshot`, `kubeadm upgrade`, `crictl ps`, ...).
- Sections follow the course sections and are added as the course reaches them.

---

## 0. Exam environment

Per-topic detail: [`commands/setup.md`](commands/setup.md).

```bash
alias k >/dev/null 2>&1 || alias k=kubectl
export do="--dry-run=client -o yaml"
export now="--force --grace-period=0"
kubectl config use-context <context-from-the-task>   # before every task
```

## 2. Core concepts

### 2a. Cluster architecture (chapter 02-01)

Per-topic detail: [`commands/cluster-architecture.md`](commands/cluster-architecture.md).

```bash
kubectl get nodes -o wide                        # roles, versions, internal IPs, container runtime
kubectl -n kube-system get pods -o wide          # control plane static Pods: <component>-<node-name>
kubectl get pods -v=6                            # shows the HTTPS request kubectl sends to :6443
kubectl get --raw='/readyz?verbose'              # API server health checks, including etcd
kubectl -n kube-node-lease get leases            # one heartbeat Lease per node

# On a control plane node
ls /etc/kubernetes/manifests/                    # etcd, kube-apiserver, kube-controller-manager, kube-scheduler
crictl ps -a | grep kube-apiserver               # when kubectl itself is down
crictl logs <container-id>

# On any node
systemctl status kubelet
journalctl -u kubelet --no-pager | tail -50
systemctl status containerd
cat /var/lib/kubelet/config.yaml

# kube-proxy
kubectl -n kube-system get daemonset kube-proxy
kubectl -n kube-system get configmap kube-proxy -o yaml | grep mode
curl -s http://localhost:10249/proxyMode         # on a node
iptables -t nat -L KUBE-SERVICES -n | grep <service-name>
iptables-save -t nat | grep <service-name>
```

### 2b. Docker vs containerd (chapter 02-02)

Per-topic detail: [`commands/container-runtimes.md`](commands/container-runtimes.md).

```bash
# crictl — the exam tool; talks CRI like the kubelet, knows about Pods
crictl pods
crictl ps -a                                     # exited containers too
crictl ps -a | grep kube-apiserver               # control plane crash-loop: find it...
crictl logs <container-id>                       # ...and read why
crictl exec -it <container-id> sh
crictl inspect <container-id>; crictl inspectp <pod-id>; crictl inspecti <image>
crictl images; crictl pull busybox; crictl rmi <image>
crictl info
crictl --runtime-endpoint unix:///run/containerd/containerd.sock ps
export CONTAINER_RUNTIME_ENDPOINT=unix:///run/containerd/containerd.sock
cat /etc/crictl.yaml                             # runtime-endpoint / image-endpoint

# ctr — ships with containerd, low level, full image names
ctr namespaces ls
ctr -n k8s.io containers ls                      # Kubernetes' containers live in k8s.io
ctr images pull docker.io/library/redis:alpine

# nerdctl — Docker-compatible CLI for containerd
nerdctl run --name webserver -p 80:80 -d nginx
nerdctl --namespace k8s.io ps

# The runtime processes on a node
systemctl status containerd
ps -ef | grep -E 'containerd|runc' | grep -v grep   # daemon + one shim per Pod; runc already exited
grep containerRuntimeEndpoint /var/lib/kubelet/config.yaml
```

### 2c. etcd for beginners (chapter 02-03)

Per-topic detail: [`commands/etcd.md`](commands/etcd.md).

```bash
# Install from release binaries (lab only — kubeadm runs etcd as a static Pod)
ETCD_VER=v3.x.y
curl -L https://github.com/etcd-io/etcd/releases/download/${ETCD_VER}/etcd-${ETCD_VER}-linux-amd64.tar.gz -o etcd.tar.gz
tar xzvf etcd.tar.gz && cd etcd-${ETCD_VER}-linux-amd64
./etcd                                           # listens on 2379 (client) and 2380 (peer)

export ETCDCTL_API=3                             # default from etcd v3.4; harmless to set
etcdctl version
etcdctl put key1 value1
etcdctl get key1
etcdctl get key1 -w json                         # create_revision, mod_revision, version
etcdctl get /app --prefix
etcdctl get "" --prefix --keys-only              # every key
etcdctl del key1
etcdctl watch key1                               # stream changes (another terminal: put)
etcdctl watch key1 --rev=1                       # replay from a revision
etcdctl endpoint health
etcdctl member list
etcdutl version                                  # offline tool: restore, status, defrag
```

### 2d. etcd in Kubernetes (chapter 02-04)

Per-topic detail: [`commands/etcd.md`](commands/etcd.md#the-clusters-etcd-kubeadm).

```bash
kubectl -n kube-system get pods | grep etcd      # kubeadm: static Pod etcd-<node>
systemctl status etcd                            # from scratch: systemd service
cat /etc/kubernetes/manifests/etcd.yaml          # data-dir, client URLs, cert paths
grep etcd /etc/kubernetes/manifests/kube-apiserver.yaml   # --etcd-servers, --etcd-cafile/certfile/keyfile

# etcdctl inside the etcd Pod (no sh -c: the image may have no shell)
kubectl -n kube-system exec etcd-controlplane -- etcdctl \
  --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  get / --prefix --keys-only --limit=10
# ... get /registry/pods --prefix --keys-only
# ... get /registry/minions --prefix --keys-only     # nodes
# ... member list -w table
```

### 2e. kube-apiserver (chapter 02-05)

Per-topic detail: [`commands/kube-apiserver.md`](commands/kube-apiserver.md).

```bash
kubectl get nodes -v=6                           # the HTTPS request behind a kubectl command
kubectl get --raw /api/v1/nodes                  # same request, raw JSON
kubectl -n kube-system get pods | grep apiserver # kubeadm: static Pod kube-apiserver-<node>
cat /etc/kubernetes/manifests/kube-apiserver.yaml          # kubeadm
cat /etc/systemd/system/kube-apiserver.service             # from scratch
ps -aux | grep [k]ube-apiserver | tr ' ' '\n' | grep -- '^--'   # either: the flags it actually runs with
crictl ps -a | grep kube-apiserver               # API server down: find the container...
crictl logs <container-id>                       # ...and read why
wget https://dl.k8s.io/release/v1.xx.y/bin/linux/amd64/kube-apiserver
```

### 2f. kube-controller-manager (chapter 02-06)

Per-topic detail: [`commands/kube-controller-manager.md`](commands/kube-controller-manager.md).

```bash
kubectl -n kube-system get pods | grep controller-manager
cat /etc/kubernetes/manifests/kube-controller-manager.yaml      # kubeadm
cat /etc/systemd/system/kube-controller-manager.service         # from scratch
ps -aux | grep [k]ube-controller-manager | tr ' ' '\n' | grep -- '^--'
kubectl -n kube-system logs kube-controller-manager-controlplane
kubectl -n kube-system get lease kube-controller-manager -o jsonpath='{.spec.holderIdentity}{"\n"}'   # active leader
kubectl get nodes                                # NotReady after ~50 s of silence
kubectl describe node node01 | grep -A3 Taints   # node.kubernetes.io/unreachable
kubectl get pod <pod> -o jsonpath='{.spec.tolerations}'   # the default 300 s tolerations
```

### 2g. kube-scheduler (chapter 02-07)

Per-topic detail: [`commands/kube-scheduler.md`](commands/kube-scheduler.md).

```bash
kubectl -n kube-system get pods | grep scheduler
cat /etc/kubernetes/manifests/kube-scheduler.yaml               # kubeadm
cat /etc/systemd/system/kube-scheduler.service                  # from scratch (settings in --config file)
ps -aux | grep [k]ube-scheduler | tr ' ' '\n' | grep -- '^--'
kubectl get pods --field-selector spec.nodeName= -A             # Pods with no node yet
kubectl describe pod <pod> | grep -A5 Events                    # FailedScheduling: which filter failed
kubectl get events -A --field-selector reason=FailedScheduling
kubectl get pod <pod> -o jsonpath='{.spec.nodeName}{"\n"}'      # where it was placed
```

### 2h. kubelet (chapter 02-08)

Per-topic detail: [`commands/kubelet.md`](commands/kubelet.md).

```bash
ssh node01
systemctl status kubelet
systemctl enable --now kubelet                   # if stopped
journalctl -u kubelet --no-pager | tail -50      # why it is failing
ps -aux | grep [k]ubelet | tr ' ' '\n' | grep -- '^--'
systemctl cat kubelet                            # unit + 10-kubeadm.conf drop-in
cat /var/lib/kubelet/config.yaml                 # staticPodPath, cgroupDriver, clusterDNS ...
cat /var/lib/kubelet/kubeadm-flags.env
grep server /etc/kubernetes/kubelet.conf         # API server address it uses
systemctl daemon-reload && systemctl restart kubelet
kubectl get nodes -o wide                        # Ready again?
```

### 2i. kube-proxy (chapter 02-09)

Per-topic detail: [`commands/kube-proxy.md`](commands/kube-proxy.md).

```bash
kubectl -n kube-system get daemonset kube-proxy                 # DESIRED = number of nodes
kubectl -n kube-system get pods -o wide | grep kube-proxy       # one per node
kubectl -n kube-system get configmap kube-proxy -o yaml         # config.conf: mode, clusterCIDR ...
kubectl -n kube-system edit configmap kube-proxy
kubectl -n kube-system rollout restart daemonset kube-proxy     # pick up the change
kubectl -n kube-system logs ds/kube-proxy | head
curl -s http://localhost:10249/proxyMode                        # on a node
iptables -t nat -L KUBE-SERVICES -n | grep <service-name>
```

### 2j. Pods (chapter 02-10)

Per-topic detail: [`commands/pods.md`](commands/pods.md).

```bash
kubectl run nginx --image=nginx                  # one Pod, named nginx
kubectl run nginx --image=nginx --dry-run=client -o yaml > pod.yaml
kubectl run busybox --image=busybox --restart=Never -- sleep 3600
kubectl run tmp --image=busybox --rm -it --restart=Never -- sh
kubectl get pods -o wide                         # Pod IP and node
kubectl describe pod nginx                       # events at the bottom
kubectl get pod nginx -o yaml
kubectl logs nginx -c <container>                # one container of a multi-container Pod
kubectl exec -it nginx -c <container> -- sh
kubectl delete pod nginx
```

### 2k. Pods with YAML (chapter 02-11)

Per-topic detail: [`commands/pods.md`](commands/pods.md#manifests).

```bash
kubectl run myapp-pod --image=nginx --labels=app=myapp,type=front-end --dry-run=client -o yaml > pod.yaml
kubectl apply -f pod.yaml --dry-run=server       # full validation, stores nothing
kubectl apply -f pod.yaml                        # create or update
kubectl create -f pod.yaml                       # errors if it exists
kubectl replace --force -f pod.yaml              # delete and recreate
kubectl api-resources | grep -i deployment       # correct apiVersion for a kind
kubectl explain pod.spec.containers              # fields, types, -required-
kubectl explain pod --recursive | less
```

```bash
# Change a field a running Pod does not allow (only images, tolerations, activeDeadlineSeconds, labels are editable)
kubectl edit pod webapp                          # rejected; :q! prints /tmp/kubectl-edit-XXXX.yaml
kubectl replace --force -f /tmp/kubectl-edit-XXXX.yaml
kubectl edit deployment web                      # Pod in a Deployment: edit the template, a rollout follows
```

### 2l. ReplicaSets (chapter 02-12)

Per-topic detail: [`commands/replicasets.md`](commands/replicasets.md).

```bash
kubectl apply -f replicaset-definition.yaml
kubectl get rs -o wide                           # DESIRED, CURRENT, READY, IMAGES, SELECTOR
kubectl get rc                                   # legacy ReplicationControllers
kubectl describe rs myapp-replicaset
kubectl get pods -l type=front-end --show-labels
kubectl scale --replicas=6 rs/myapp-replicaset   # file unchanged
kubectl scale --replicas=6 -f replicaset-definition.yaml
kubectl edit rs myapp-replicaset                 # running Pods keep the old template
kubectl delete pod -l type=front-end             # recreate from the new template
kubectl delete rs myapp-replicaset               # also deletes its Pods
kubectl delete rs myapp-replicaset --cascade=orphan   # keeps the Pods
```

### 2m. Deployments (chapter 02-13)

Per-topic detail: [`commands/deployments.md`](commands/deployments.md).

```bash
kubectl create deployment myapp --image=nginx:1.27 --replicas=3 --dry-run=client -o yaml > deploy.yaml
kubectl apply -f deploy.yaml
kubectl get deploy,rs,pods
kubectl get all
kubectl set image deployment/myapp <container>=nginx:1.28
kubectl rollout status deployment/myapp
kubectl rollout history deployment/myapp
kubectl rollout history deployment/myapp --revision=2
kubectl rollout undo deployment/myapp
kubectl rollout undo deployment/myapp --to-revision=1
kubectl rollout pause deployment/myapp
kubectl rollout resume deployment/myapp
kubectl rollout restart deployment/myapp
kubectl scale deployment/myapp --replicas=6
kubectl explain deployment.spec.strategy.rollingUpdate
```

### 2n. Services (chapter 02-14)

Per-topic detail: [`commands/services.md`](commands/services.md).

```bash
kubectl expose deployment myapp --port=80 --target-port=8080 --type=NodePort --name=myapp-service --dry-run=client -o yaml > svc.yaml
kubectl create service nodeport myapp-service --tcp=80:8080 --node-port=30008 --dry-run=client -o yaml > svc.yaml   # fix the selector
kubectl create service externalname my-service --external-name=my.database.example.com
kubectl apply -f svc.yaml
kubectl get svc                                  # TYPE, CLUSTER-IP, PORT(S)
kubectl describe svc myapp-service               # Selector, TargetPort, Endpoints
kubectl get endpointslices -l kubernetes.io/service-name=myapp-service
kubectl get pods --show-labels                   # compare with the selector
curl http://<node-ip>:30008
kubectl run tmp --image=busybox:1.28 --rm -it --restart=Never -- nslookup my-service
```

### 2o. ClusterIP Services (chapter 02-15)

Per-topic detail: [`commands/services.md`](commands/services.md#clusterip).

```bash
kubectl expose deployment back-end --port=80 --target-port=8080 --dry-run=client -o yaml > svc.yaml
kubectl create service clusterip back-end --tcp=80:8080 --dry-run=client -o yaml > svc.yaml   # fix the selector
kubectl create service clusterip db --clusterip=None --dry-run=client -o yaml                  # headless
kubectl run tmp --image=busybox:1.28 --rm -it --restart=Never -- nslookup back-end
kubectl run tmp --image=busybox:1.28 --rm -it --restart=Never -- nslookup back-end.prod
kubectl run tmp --image=busybox --rm -it --restart=Never -- wget -qO- -T 3 http://back-end:80
kubectl -n kube-system get pods -l k8s-app=kube-dns
```

### 2p. LoadBalancer Services (chapter 02-16)

Per-topic detail: [`commands/services.md`](commands/services.md#loadbalancer).

```bash
kubectl expose deployment myapp --port=80 --type=LoadBalancer --name=myapp-service --dry-run=client -o yaml > svc.yaml
kubectl create service loadbalancer myapp-service --tcp=80:80 --dry-run=client -o yaml > svc.yaml   # fix the selector
kubectl get svc myapp-service -w                 # EXTERNAL-IP: <pending> until provisioned
kubectl get svc myapp-service -o jsonpath='{.status.loadBalancer.ingress[0].ip}{"\n"}'
kubectl get svc myapp-service -o jsonpath='{.spec.ports[0].nodePort}{"\n"}'
curl http://<node-ip>:<node-port>                # works with or without a cloud load balancer
```

### 2q. Namespaces (chapter 02-17)

Per-topic detail: [`commands/namespaces.md`](commands/namespaces.md).

```bash
kubectl create namespace dev
kubectl get ns
kubectl get pods -n kube-system
kubectl get pods -A
kubectl config set-context --current --namespace=dev
kubectl config view --minify | grep namespace
kubectl api-resources --namespaced=false
kubectl run tmp --image=busybox:1.28 --rm -it --restart=Never -- nslookup db-service.dev
kubectl exec <pod> -- cat /etc/resolv.conf
kubectl create quota compute-quota -n dev --hard=pods=10,requests.cpu=4,requests.memory=5Gi
kubectl describe quota -n dev
kubectl delete namespace dev                     # deletes everything in it
```

### 2r. Imperative vs declarative (chapter 02-18)

Per-topic detail: [`commands/imperative.md`](commands/imperative.md).

```bash
# Imperative commands
kubectl run nginx --image=nginx
kubectl create deployment nginx --image=nginx
kubectl expose deployment nginx --port=80
kubectl edit deployment nginx
kubectl scale deployment nginx --replicas=5
kubectl set image deployment nginx nginx=nginx:1.18

# Imperative object configuration
kubectl create -f nginx.yaml
kubectl replace -f nginx.yaml
kubectl replace --force -f nginx.yaml
kubectl delete -f nginx.yaml

# Declarative object configuration
kubectl apply -f nginx.yaml
kubectl apply -f /path/to/config-files
kubectl apply -f /path/to/config-files --prune -l app=nginx   # prune needs a selector or --all

# Generate
kubectl run nginx --image=nginx --dry-run=client -o yaml > pod.yaml
kubectl create deployment nginx --image=nginx --replicas=4 --dry-run=client -o yaml > deploy.yaml
```

### 2s. kubectl explain (chapter 02-19)

Per-topic detail: [`commands/discovery.md`](commands/discovery.md).

```bash
kubectl api-resources
kubectl api-resources | grep -i ingress
kubectl api-resources --namespaced=false
kubectl api-resources --api-group=apps
kubectl api-resources -o wide                    # + VERBS, CATEGORIES
kubectl explain pods
kubectl explain pods.spec.containers
kubectl explain deploy.spec.strategy.rollingUpdate
kubectl explain pods --recursive | grep -i toleration
kubectl explain pods --recursive --max-depth=2
kubectl explain deployments --api-version=apps/v1
kubectl create deployment --help                 # examples and flags
kubectl options                                  # global flags
```

### 2t. kubectl apply (chapter 02-20)

Per-topic detail: [`commands/apply.md`](commands/apply.md).

```bash
kubectl apply -f web.yaml
kubectl diff -f web.yaml                              # preview; exit 1 = changes
kubectl apply -f web.yaml --dry-run=server
kubectl apply view-last-applied deployment/web
kubectl apply set-last-applied -f web.yaml            # annotation := file, object unchanged
kubectl apply edit-last-applied deployment/web
kubectl create -f web.yaml --save-config              # create, but write the annotation
kubectl apply --server-side -f web.yaml
kubectl apply --server-side --force-conflicts -f web.yaml
kubectl get deploy web -o yaml --show-managed-fields
```

## 3. Scheduling

### 3a. Manual scheduling (chapter 03-01)

Per-topic detail: [`commands/scheduling.md`](commands/scheduling.md).

```bash
kubectl get pods -o wide                                  # NODE <none> = not bound
kubectl describe pod nginx | grep -A3 Events              # <none> = no scheduler looked
kubectl get pods -n kube-system | grep scheduler
kubectl run nginx --image=nginx --dry-run=client -o yaml > nginx.yaml   # add spec.nodeName
kubectl replace --force -f nginx.yaml                     # nodeName on an existing Pod
kubectl create --raw /api/v1/namespaces/default/pods/nginx/binding -f binding.json
```

### 3b. Labels and selectors (chapter 03-02)

Per-topic detail: [`commands/labels.md`](commands/labels.md).

```bash
kubectl get pods -l app=App1,function=Front-end       # AND
kubectl get pods -l 'env in (prod,dev)'
kubectl get all -l env=prod
kubectl get pods -l env=prod --no-headers | wc -l
kubectl get pods --show-labels
kubectl get pods -L app,function
kubectl label pod web env=prod [--overwrite]
kubectl label pod web env-
kubectl annotate pod web buildversion=1.34
```

### 3c. Taints and tolerations (chapter 03-03)

Per-topic detail: [`commands/scheduling.md`](commands/scheduling.md).

```bash
kubectl taint nodes node1 app=blue:NoSchedule
kubectl taint nodes node1 app=blue:NoSchedule-        # remove (trailing -)
kubectl taint nodes node1 app-                        # remove every taint with key app
kubectl taint nodes controlplane node-role.kubernetes.io/control-plane:NoSchedule-
kubectl describe node node1 | grep -A3 Taints
kubectl get nodes -o custom-columns=NAME:.metadata.name,TAINTS:.spec.taints
kubectl get pod web -o jsonpath='{.spec.tolerations}{"\n"}'
```

### 3d. Node selectors (chapter 03-04)

Per-topic detail: [`commands/scheduling.md`](commands/scheduling.md).

```bash
kubectl label nodes node01 size=Large
kubectl label nodes node01 size-                      # remove
kubectl get nodes --show-labels
kubectl get nodes -L size
kubectl get nodes -l size=Large
kubectl get pod myapp-pod -o wide                     # which node?
```

### 3e. Node affinity (chapter 03-05)

Per-topic detail: [`commands/scheduling.md`](commands/scheduling.md).

```bash
kubectl explain pod.spec.affinity.nodeAffinity --recursive
kubectl get nodes -L size,disktype
kubectl get pod myapp-pod -o yaml | grep -A15 affinity:
kubectl get pods -o wide                              # did every replica land on a matching node?
kubectl rollout restart deployment web                # reschedule after relabelling nodes
```

### 3f. Node affinity vs taints and tolerations (chapter 03-06)

Per-topic detail: [`commands/scheduling.md`](commands/scheduling.md).

```bash
kubectl taint nodes node-red color=red:NoSchedule     # keep others off
kubectl label nodes node-red color=red                # for affinity to match
kubectl get pods -o wide
kubectl get pods -A -o wide --field-selector spec.nodeName=node-red
```

### 3g. Resource requirements (chapter 03-07)

Per-topic detail: [`commands/resources.md`](commands/resources.md).

```bash
kubectl set resources deployment web --requests=cpu=100m,memory=128Mi --limits=cpu=500m,memory=256Mi
kubectl describe node node01 | grep -A8 "Allocated resources"
kubectl top node; kubectl top pod
kubectl get pod web -o jsonpath='{.status.qosClass}{"\n"}'
kubectl describe pod web | grep -A3 "Last State"        # OOMKilled?
kubectl create quota q -n dev --hard=requests.cpu=4,requests.memory=4Gi,limits.cpu=10,limits.memory=10Gi,pods=10
kubectl describe quota -n dev
kubectl describe limitrange -n dev
kubectl describe rs -l app=web                          # quota / LimitRange rejections
```

### 3h. DaemonSets (chapter 03-08)

Per-topic detail: [`commands/daemonsets.md`](commands/daemonsets.md).

```bash
kubectl get ds -A                                     # DESIRED = eligible nodes
kubectl create deployment agent --image=nginx --dry-run=client -o yaml > ds.yaml
# kind: DaemonSet; delete replicas, strategy, status
kubectl apply -f ds.yaml
kubectl get pods -l app=agent -o wide                 # one per node
kubectl rollout status ds/agent
kubectl get pod <daemon-pod> -o yaml | grep -A8 nodeAffinity
```

### 3i. Static Pods (chapter 03-09)

Per-topic detail: [`commands/static-pods.md`](commands/static-pods.md).

```bash
ssh node01
ps -aux | grep [k]ubelet | grep -o -- '--config=[^ ]*'     # or --pod-manifest-path
grep staticPodPath /var/lib/kubelet/config.yaml
kubectl run static-busybox --image=busybox --dry-run=client -o yaml \
  --command -- sleep 1000 > /etc/kubernetes/manifests/static-busybox.yaml   # create
rm /etc/kubernetes/manifests/static-busybox.yaml           # delete (kubectl delete only removes the mirror)
kubectl get pods -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,OWNER:.metadata.ownerReferences[0].kind | grep Node
crictl ps -a | grep kube-apiserver                         # API server down: look with crictl
```

### 3j. PriorityClasses (chapter 03-10)

Per-topic detail: [`commands/priority-classes.md`](commands/priority-classes.md).

```bash
kubectl get pc
kubectl create priorityclass high-priority --value=1000000000 --description="critical" [--preemption-policy=Never] [--global-default=true]
# Pod: spec.priorityClassName: high-priority (Deployment: spec.template.spec)
kubectl get pod nginx -o jsonpath='{.spec.priority}{"\n"}'
kubectl get pod big -o jsonpath='{.status.nominatedNodeName}{"\n"}'
```

### 3k. Multiple schedulers (chapter 03-11)

Per-topic detail: [`commands/multiple-schedulers.md`](commands/multiple-schedulers.md).

```bash
kubectl -n kube-system create configmap my-scheduler-config --from-file=my-scheduler-config.yaml
# scheduler Pod: kube-scheduler --config=/etc/kubernetes/my-scheduler/my-scheduler-config.yaml
# Pod: spec.schedulerName: my-scheduler
kubectl get events -o wide | grep Scheduled     # SOURCE column
```

### 3l. Scheduler profiles (chapter 03-12)

Per-topic detail: [`commands/scheduler-profiles.md`](commands/scheduler-profiles.md).

```bash
# kubeadm: add --config + hostPath mount in /etc/kubernetes/manifests/kube-scheduler.yaml
# config must set clientConnection.kubeconfig (--kubeconfig is ignored with --config)
kubectl get events -o wide | grep Scheduled     # SOURCE = profile name
```

### 3m. Admission controllers (chapter 03-13)

Per-topic detail: [`commands/admission-controllers.md`](commands/admission-controllers.md).

```bash
grep admission-plugins /etc/kubernetes/manifests/kube-apiserver.yaml
kubectl -n kube-system exec kube-apiserver-controlplane -- kube-apiserver -h | grep enable-admission-plugins
# edit manifest: --enable-admission-plugins=NodeRestriction,X  --disable-admission-plugins=Y
watch crictl ps --name kube-apiserver
```

### 3n. Admission webhooks (chapter 03-14)

Per-topic detail: [`commands/admission-webhooks.md`](commands/admission-webhooks.md).

```bash
kubectl -n webhook-demo create secret tls webhook-server-tls --cert=server.crt --key=server.key
kubectl get mutatingwebhookconfigurations,validatingwebhookconfigurations
kubectl get pod <pod> -o yaml          # what the mutating webhook changed
```

## 4. Logging and monitoring

Per-topic detail: [`commands/monitoring.md`](commands/monitoring.md).

```bash
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl get apiservice | grep metrics                    # metrics API available?
kubectl top node --sort-by=cpu
kubectl top pod -A --sort-by=memory --no-headers | head -1
kubectl top pod <pod> --containers
```

Per-topic detail: [`commands/logging.md`](commands/logging.md).

```bash
kubectl logs <pod> -c <container> -f       # -c whenever the Pod has more than one container
kubectl logs <pod> --previous              # crashed instance
kubectl logs -l app=web --prefix --tail=20
crictl logs <container-id>                 # on the node, when kubectl can't reach the logs
ls /var/log/pods/
```

## 5. Application lifecycle management

Per-topic detail: [`commands/rollouts.md`](commands/rollouts.md).

```bash
kubectl set image deploy/<d> <container>=<image>
kubectl annotate deploy/<d> kubernetes.io/change-cause="<why>"   # --record is deprecated
kubectl rollout status deploy/<d>
kubectl rollout history deploy/<d> --revision=N
kubectl rollout undo deploy/<d> --to-revision=N
```

Per-topic detail: [`commands/container-commands.md`](commands/container-commands.md).

```bash
docker run ubuntu sleep 5                # args replace CMD
docker run --entrypoint sleep2.0 img 10  # replaces ENTRYPOINT
docker image inspect img --format 'EP={{json .Config.Entrypoint}} CMD={{json .Config.Cmd}}'
crictl inspecti <image> | grep -A3 -E '"(Entrypoint|Cmd)"'   # on a node
k run sleeper --image=busybox $do --command -- sleep 3600   # command (ENTRYPOINT); without --command: args (CMD)
k replace --force -f /tmp/kubectl-edit-xxxx.yaml             # after a refused edit of command/args
```

Per-topic detail: [`commands/env-vars.md`](commands/env-vars.md).

```bash
k set env deploy/<d> --from=configmap/<cm> [--keys=K] [--prefix=P_]
k set env deploy/<d> --list
k exec <pod> -- env | sort
k rollout restart deploy/<d>               # pick up a changed ConfigMap/Secret
```

Per-topic detail: [`commands/configmaps.md`](commands/configmaps.md).

```bash
k create cm app-config --from-file=app.properties            # one key = whole file
k create cm app-config --from-env-file=app.env               # one key per line
k get cm app-config -o jsonpath='{.data.app\.properties}'
k create cm app-config --from-file=app.properties $do | k apply -f -   # update in place
```

Per-topic detail: [`commands/secrets.md`](commands/secrets.md).

```bash
k create secret generic app-secret --from-literal=DB_Password=paswrd
echo -n 'paswrd' | base64                    # -n: no newline in the value
k get secret app-secret -o jsonpath='{.data.DB_Password}' | base64 -d
k set env deploy/<d> --from=secret/app-secret
```

```bash
head -c 32 /dev/urandom | base64                     # encryption-at-rest key
etcdctl <certs> get /registry/secrets/<ns>/<name> | hexdump -C   # k8s:enc:<provider>:v1:<key>: = encrypted
k get secrets -A -o json | k replace -f -            # re-encrypt existing Secrets
```

Per-topic detail: [`commands/multi-container.md`](commands/multi-container.md).

```bash
k logs <pod> -c <container> [--previous]   # -c picks the container
k logs <pod> --all-containers
k exec -it <pod> -c <container> -- sh
k get pod <pod> -o jsonpath='{.spec.containers[*].name}'
```

```bash
k logs <pod> -c <init-container>           # Pod stuck in Init:0/2, Init:Error, Init:CrashLoopBackOff
k get pod <pod> -o jsonpath='{.spec.initContainers[*].name}'
```

```bash
k get pod <pod> -o jsonpath='{range .status.containerStatuses[*]}{.name}{"\t"}{.restartCount}{"\n"}{end}'   # per-container restarts
```

Per-topic detail: [`commands/scaling.md`](commands/scaling.md).

```bash
k scale deploy <d> --replicas=5
k set resources deploy <d> --requests=cpu=200m,memory=256Mi   # vertical; starts a rollout
kubeadm token create --print-join-command                     # add a node
k get hpa
```

```bash
k autoscale deploy <d> --cpu=50% --min=1 --max=10   # kubectl 1.34+; older: --cpu-percent=50
k describe hpa <name>                               # why it is (not) scaling
```

```bash
k edit pod <p> --subresource resize                 # change CPU/memory of a running Pod (1.33+)
```

```bash
k describe vpa <name>                               # Target = recommended request
```

## 6. Cluster maintenance

Per-topic detail: [`commands/node-maintenance.md`](commands/node-maintenance.md).

```bash
k drain node-1 --ignore-daemonsets      # cordon + evict (add --force for bare Pods, --delete-emptydir-data for emptyDir)
k cordon node-1                         # unschedulable only
k uncordon node-1                       # schedulable again; Pods don't move back
k get pods -A -o wide --field-selector spec.nodeName=node-1
```

Per-topic detail: [`commands/upgrades.md`](commands/upgrades.md).

```bash
k version                                  # client and API server versions
k get nodes                                # kubelet version per node
k -n kube-system get pods -o custom-columns=NAME:.metadata.name,IMAGE:.spec.containers[0].image
```

```bash
sudo sed -i 's|/v1.36/|/v1.37/|' /etc/apt/sources.list.d/kubernetes.list && sudo apt-get update
sudo apt-get install -y kubeadm='1.37.3-*'   # unhold / hold around it
sudo kubeadm upgrade plan
sudo kubeadm upgrade apply v1.37.3           # first control plane node
sudo kubeadm upgrade node                    # other control plane nodes and workers
sudo apt-get install -y kubelet='1.37.3-*' kubectl='1.37.3-*'
sudo systemctl daemon-reload && sudo systemctl restart kubelet
```

### Backup and restore (chapter 06-04)

Per-topic detail: [`commands/etcd.md`](commands/etcd.md#backup-and-restore-kubeadm).

```bash
etcdctl --endpoints=https://127.0.0.1:2379 --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save /opt/backup/etcd-snapshot.db
etcdutl snapshot status /opt/backup/etcd-snapshot.db -w table
etcdutl snapshot restore /opt/backup/etcd-snapshot.db --data-dir /var/lib/etcd-from-backup
vi /etc/kubernetes/manifests/etcd.yaml   # etcd-data hostPath -> /var/lib/etcd-from-backup
```

## 7. Security

Per-topic detail: [`commands/security.md`](commands/security.md).

```bash
grep authorization-mode /etc/kubernetes/manifests/kube-apiserver.yaml   # Node,RBAC on kubeadm
k auth whoami
k auth can-i <verb> <resource> [--as <user>]
k auth can-i --list
```

```bash
curl -k https://<cp-ip>:6443/api/v1/pods -H "Authorization: Bearer <token>"   # static token file user
k config set-credentials user10 --token=<token> && k get pods --user=user10
```

```bash
openssl genrsa -out x.key 2048
openssl req -new -key x.key -subj "/CN=name" -out x.csr
openssl x509 -req -in x.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 -out x.crt
openssl x509 -in x.crt -noout -text                     # Subject, Issuer, Validity, SANs
openssl verify -CAfile ca.crt x.crt
```

```bash
ls /etc/kubernetes/pki/ /etc/kubernetes/pki/etcd/
kubeadm certs check-expiration
grep client-certificate-data /etc/kubernetes/admin.conf | awk '{print $2}' | base64 -d | openssl x509 -noout -subject
```

```bash
openssl req -x509 -new -key ca.key -subj "/CN=KUBERNETES-CA" -days 3650 -out ca.crt   # CA (CA:TRUE)
openssl req -new -key u.key -subj "/CN=jane/O=dev-team" -out u.csr                      # user CSR: O = group
curl https://<api>:6443/api/v1/pods --key admin.key --cert admin.crt --cacert ca.crt
```

```bash
openssl x509 -in <crt> -noout -subject -issuer -enddate -ext subjectAltName
for c in $(find /etc/kubernetes/pki -name '*.crt'); do echo "== $c"; openssl x509 -in "$c" -noout -subject -issuer -enddate; done
crictl ps -a | grep -E 'kube-apiserver|etcd' && crictl logs <id>   # when kubectl doesn't answer
journalctl -u etcd.service -l                                       # hard-way clusters
```

```bash
k get csr
k certificate approve jane          # / deny
k get csr jane -o jsonpath='{.status.certificate}' | base64 -d > jane.crt
k get csr jane -o jsonpath='{.spec.request}' | base64 -d | openssl req -noout -subject
```

Per-topic detail: [`commands/kubeconfig.md`](commands/kubeconfig.md).

```bash
k config get-contexts
k config use-context <ctx>                        # persistent
k --context <ctx> get pods                        # one command
k config set-context --current --namespace=<ns>
k config set-credentials <user> --client-certificate=<crt> --client-key=<key> --embed-certs=true
k config set-context <ctx> --cluster=<cluster> --user=<user> --namespace=<ns>
k config view --minify
```

kubectx and kubens ([07-18](07-security/18-kubectx-and-kubens.md), not on the exam machine):

```bash
kubectx prod ; kubectx -     # switch context, switch back
kubens payments ; kubens -   # switch namespace, switch back
kubectx -r prod              # read-only shell
```

API groups ([07-09](07-security/09-api-groups.md)):

```bash
k api-resources | grep -i <kind>                # APIVERSION: group before "/", none = core ("")
k api-resources --api-group=''                  # core group only
k get deploy -v=6                               # the REST path kubectl calls
k get --raw /apis | jq -r '.groups[].name'
k proxy &                                       # kubectl proxy: 127.0.0.1:8001, your kubeconfig identity
curl http://localhost:8001/api/v1/pods
curl -k https://localhost:6443/version          # anonymous allowed; / gives 403
```

Authorization ([07-10](07-security/10-authorization.md)):

```bash
grep authorization-mode /etc/kubernetes/manifests/kube-apiserver.yaml   # kubeadm: Node,RBAC
k auth can-i delete nodes --as developer
k auth can-i list pods --as jane --as-group dev-users -n dev
openssl req -new -key jane.key -subj "/CN=jane/O=dev-users" -out jane.csr   # group = O=
```

RBAC ([07-11](07-security/11-rbac.md)):

```bash
k create role developer -n dev --verb=get,list,watch,create,update,delete --resource=pods
k create rolebinding devuser-developer-binding -n dev --role=developer --user=dev-user
k get rolebindings -A -o wide                       # who is bound to what
k describe role developer -n dev
k auth can-i create pods -n dev --as dev-user
k auth can-i --list -n dev --as dev-user
```

ClusterRoles ([07-12](07-security/12-cluster-roles.md)):

```bash
k api-resources --namespaced=false
k create clusterrole node-admin --verb=get,list,watch,delete --resource=nodes
k create clusterrolebinding michelle-node-admin --clusterrole=node-admin --user=michelle
k create rolebinding dev-view -n dev --clusterrole=view --user=jane      # one namespace only
k auth can-i list nodes --as michelle
```

ServiceAccounts ([07-13](07-security/13-service-accounts.md)):

```bash
k create sa dashboard-sa
k set serviceaccount deploy/web dashboard-sa
k create rolebinding sa-read --role=pod-reader --serviceaccount=default:dashboard-sa
k auth can-i list pods --as system:serviceaccount:default:dashboard-sa
k create token dashboard-sa --duration 2h
k exec <pod> -- ls /var/run/secrets/kubernetes.io/serviceaccount
```

Image security ([07-14](07-security/14-image-security.md)):

```bash
k create secret docker-registry regcred --docker-server=<reg> --docker-username=<u> --docker-password=<p>
# Pod: spec.imagePullSecrets: [{name: regcred}]   (same namespace)
k patch sa default -p '{"imagePullSecrets": [{"name": "regcred"}]}'
k describe pod <pod> | tail -20                  # ImagePullBackOff reason
crictl pull --creds <u>:<p> <image>              # test on the node
```

Container users and capabilities ([07-15](07-security/15-docker-security.md)):

```bash
k exec <pod> -- id
k exec <pod> -- grep Cap /proc/1/status          # CapEff
capsh --decode=<hex>                             # on the node
ps -ef | grep '<command>'                        # container process on the host
```

Security contexts ([07-16](07-security/16-security-contexts.md)):

```bash
k explain pod.spec.containers.securityContext   # capabilities: container level only
k replace --force -f pod.yaml                   # apply securityContext changes
k exec <pod> -- id
k label ns <ns> pod-security.kubernetes.io/enforce=restricted
```

NetworkPolicies ([07-17](07-security/17-network-policies.md)):

```bash
k get netpol -A
k describe netpol <name> -n <ns>
k get pods -n <ns> --show-labels ; k get ns --show-labels
k -n <ns> run t --rm -it --image=busybox --restart=Never --labels=app=x -- wget -qO- -T 2 http://<svc>:<port>
```

CRDs ([07-19](07-security/19-custom-resource-definitions.md)):

```bash
k get crd | grep <group>
k api-resources --api-group=<group>
k explain <kind>.spec
k get <plural> -A
```

Custom controllers ([07-20](07-security/20-custom-controllers.md)):

```bash
k get <plural> <name> -o yaml                    # status, finalizers
k -n <ns> logs deploy/<controller> --tail=50
k auth can-i list <plural>.<group> --as system:serviceaccount:<ns>:<sa> -A
```

Operators ([07-21](07-security/21-operator-framework.md)):

```bash
helm install <rel> <chart> -n <ns> --create-namespace --set crds.enabled=true
k get crd | grep <group> ; k get pods -n <ns> ; k get <kind> -A
k get csv -n <ns>                                # OLM
```

## 8. Storage

Per-topic detail: [`commands/storage.md`](commands/storage.md).

Container storage ([08-01](08-storage/01-docker-storage.md)):

```bash
docker run --mount type=volume,src=data_volume,dst=/var/lib/mysql mysql   # volume (by name)
docker run --mount type=bind,src=/data/mysql,dst=/var/lib/mysql mysql     # bind mount (by path)
docker info | grep -A1 'Storage Driver'
crictl imagefsinfo                               # node: containerd layer storage
sudo du -sh /var/lib/containerd /var/lib/kubelet/pods
```

Volumes ([08-03](08-storage/03-volumes.md)):

```bash
k explain pod.spec.volumes.<type>                # emptyDir, hostPath, configMap, secret, nfs, ...
k replace --force -f pod.yaml                    # volumes can't be edited in place
k exec <pod> -c <container> -- df -h <mountPath>
```

PersistentVolumes ([08-04](08-storage/04-persistent-volumes.md)):

```bash
k get pv ; k describe pv <pv>
k patch pv <pv> -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'
k patch pv <pv> --type=json -p '[{"op":"remove","path":"/spec/claimRef"}]'   # reuse a Released PV
```

PersistentVolumeClaims ([08-05](08-storage/05-persistent-volume-claims.md)):

```bash
k get pv,pvc -A
k describe pvc <pvc>                             # why Pending; Used By
k patch pvc <pvc> -p '{"spec":{"resources":{"requests":{"storage":"2Gi"}}}}'   # grow only
```

StorageClasses ([08-06](08-storage/06-storage-classes.md)):

```bash
k get sc
k annotate sc <sc> storageclass.kubernetes.io/is-default-class=true --overwrite
```

CSI drivers ([08-02](08-storage/02-container-storage-interface.md)):

```bash
k get csidrivers ; k get csinodes                # installed; registered per node
k get volumeattachments                          # PV attached to which node
k get sc                                         # PROVISIONER = driver name
k describe pvc <pvc>                             # why it is Pending
```

## 9. Networking

Per-topic detail: [`commands/networking.md`](commands/networking.md).

Interfaces and routes ([09-01](09-networking/01-switching-and-routing.md)):

```bash
ip -br addr ; ip link show eth0                  # addresses; state and MAC
ip route ; ip route get <ip>                     # table; which way a packet would go
echo 'net.ipv4.ip_forward = 1' | sudo tee /etc/sysctl.d/k8s.conf ; sudo sysctl --system
```

Name resolution ([09-02](09-networking/02-dns-basics.md)):

```bash
getent hosts <name> ; nslookup <name> ; dig +short <name>
k run t --rm -it --image=busybox:1.36 --restart=Never -- nslookup web.dev.svc.cluster.local
k exec <pod> -- cat /etc/resolv.conf
```

CoreDNS ([09-03](09-networking/03-coredns-basics.md)):

```bash
k -n kube-system get cm coredns -o yaml > coredns-backup.yaml ; k -n kube-system edit cm coredns
k -n kube-system rollout restart deploy coredns ; k -n kube-system logs -l k8s-app=kube-dns
```

Network namespaces and NAT ([09-04](09-networking/04-network-namespaces.md)):

```bash
ip netns ; ip netns exec <ns> ip addr ; bridge link
iptables -t nat -L -n                            # look, don't flush
```

Inside a container's network ([09-05](09-networking/05-docker-networking.md)):

```bash
crictl inspect <container-id> | grep '"pid"' ; nsenter -t <pid> -n ip addr
```

CNI ([09-06](09-networking/06-container-network-interface.md)):

```bash
ls /etc/cni/net.d/ /opt/cni/bin/                 # on a node: configuration; programs
k get pods -A -o wide | grep -Ei 'calico|cilium|flannel'
```

Nodes and ports ([09-07](09-networking/07-cluster-node-networking.md)):

```bash
sudo ss -tlnp ; nc -zv -w 2 <node> 6443          # listening here; reachable there
```

Pod network ([09-08](09-networking/08-pod-networking.md)):

```bash
grep cluster-cidr /etc/kubernetes/manifests/kube-controller-manager.yaml
k get pods -A -o wide ; ip route get <pod IP>    # test by Pod IP, then Service IP, then name
```

Pod addresses ([09-09](09-networking/09-ipam.md)):

```bash
ls /var/lib/cni/networks/<network name>/         # on a node: used addresses (host-local)
k get blockaffinities.crd.projectcalico.org      # Calico: which node owns which block
```

Service networking ([09-10](09-networking/10-service-networking.md)):

```bash
grep service-cluster-ip-range /etc/kubernetes/manifests/kube-apiserver.yaml
k get endpointslices -l kubernetes.io/service-name=<svc> ; sudo iptables-save -t nat | grep <svc>
```

Cluster DNS names ([09-11](09-networking/11-cluster-dns.md)):

```bash
k run t --rm -it --image=busybox:1.28 --restart=Never -- nslookup <svc>.<namespace>
k run t --rm -it --image=busybox:1.28 --restart=Never -- nslookup <ip-with-dashes>.<namespace>.pod.cluster.local
```

## 10. Design and install a cluster

## 11. Install with kubeadm

## 12. Helm

## 13. Kustomize

## 14. Troubleshooting

## 15. Other topics — JSONPath and advanced kubectl
