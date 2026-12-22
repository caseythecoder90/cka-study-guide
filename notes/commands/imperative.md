# Imperative commands and dry-run YAML generation

> Hand-typing YAML is slow and error-prone. Imperative commands create a resource in one line, and the same command with `--dry-run=client -o yaml` (`$do`, see [setup.md](setup.md)) prints a working manifest to edit instead. This is the biggest time-saver on the exam. The file grows with every chapter.

| Entry point | Creates |
|---|---|
| `kubectl run` | Pods only |
| `kubectl create <kind>` | Most other resources: Deployments, Services, ConfigMaps, Secrets, Jobs, CronJobs, RBAC objects, quotas, ... |
| `kubectl expose` | A Service for an existing Pod, Deployment, ReplicaSet or Service |

`--dry-run=client` builds the object in kubectl and sends nothing. `--dry-run=server` sends it for full validation and admission but still persists nothing — use it to check an edited file before applying.

Pattern: generate, edit only what the flags can't express, apply, verify.

```bash
k create <resource> <name> ... $do > x.yaml
vim x.yaml
k apply -f x.yaml
k get/describe <resource> <name>
```

## Workloads

```bash
k run web --image=nginx --port=80 --labels=app=web $do
k run tmp --image=busybox --rm -it --restart=Never -- sh   # throwaway debug Pod
k run sleeper --image=busybox $do -- sleep 3600            # after --: args (replace the image CMD)
k run sleeper --image=busybox $do --command -- sleep 3600  # with --command: command (replaces ENTRYPOINT)
k run webapp --image=nginx --env=APP_COLOR=pink $do        # env literals; valueFrom/envFrom go in the YAML
k set env deploy/web --from=configmap/app-config            # ConfigMap keys into a Deployment's env
k create deployment web --image=nginx --replicas=3 $do
k expose deployment web --port=80 --target-port=8080 --type=NodePort $do
k create configmap app --from-literal=K=V $do
k create configmap app --from-file=app.properties $do        # whole file as one key; --from-env-file splits lines into keys
k create secret generic app --from-literal=K=V $do         # kubectl base64-encodes; also: create secret tls, docker-registry
k autoscale deployment web --cpu=50% --min=1 --max=10 $do   # kubectl 1.34+; older: --cpu-percent=50
k create job once --image=busybox $do -- date
k create cronjob tick --image=busybox --schedule="*/5 * * * *" $do -- date
```


## Changing live objects

Quick for one field, but none of these update your file. See [chapter 02-18](../02-core-concepts/18-imperative-vs-declarative.md#4-live-edits-and-your-file).

```bash
k scale deployment web --replicas=5
k set image deployment web <container>=nginx:1.18
k edit deployment web
k replace --force -f web.yaml                    # delete and recreate, for fields a Pod cannot change
```

## Services

```bash
k expose deployment web --port=80 --target-port=8080 --type=NodePort --name=web-svc $do   # copies the selector; no --node-port
k create service nodeport web-svc --tcp=80:8080 --node-port=30008 $do                     # selector is app=web-svc: fix it
k create service externalname db --external-name=db.example.com $do
k create service clusterip back-end --tcp=80:8080 $do                                  # selector is app=back-end: check it
k create service clusterip db --clusterip=None $do                                     # headless
k create service loadbalancer web-svc --tcp=80:8080 $do                                 # selector is app=web-svc: check it
```

## Access control

```bash
k create serviceaccount build-bot $do
k create role pod-reader --verb=get,list,watch --resource=pods $do
k create role deploy-mgr --verb=get,list,create --resource=deployments.apps,pods $do   # group filled in; same verbs for all
k create role blue-only --verb=get,delete --resource=pods --resource-name=blue $do      # resourceNames (not for create/list)
k create rolebinding pod-reader-bind --role=pod-reader --user=jane --serviceaccount=dev:build-bot $do
k create clusterrole node-reader --verb=get,list --resource=nodes $do
k create clusterrole healthz --verb=get --non-resource-url=/healthz $do
k create rolebinding dev-view -n dev --clusterrole=view --user=jane $do                  # ClusterRole, one namespace
k create clusterrolebinding node-reader-bind --clusterrole=node-reader --group=ops $do
k create token build-bot                             # short-lived token for a ServiceAccount
k set serviceaccount deploy/web build-bot            # no run/create flag for a Pod: set it on the Deployment, or edit $do output
k create secret docker-registry regcred --docker-server=<reg> --docker-username=<u> --docker-password=<p> $do
# imagePullSecrets has no flag: add spec.imagePullSecrets to $do output, or patch the ServiceAccount
# volumes have no flag: add volumes (Pod) and volumeMounts (container) to $do output (k explain pod.spec.volumes.<type>)
# StorageClass has no generator: copy from kubernetes.io "Storage Classes"
# PersistentVolume and PersistentVolumeClaim have no generator: copy from kubernetes.io "Configure a Pod to Use a PersistentVolume for Storage"
# securityContext has no flag: add it to $do output (k explain pod.spec.containers.securityContext)
# NetworkPolicy has no generator: copy from kubernetes.io "Network Policies" and edit
# CRD has no generator: copy the CronTab CRD from kubernetes.io "Extend the Kubernetes API with CustomResourceDefinitions"
k run t --rm -it --image=busybox --restart=Never --labels=app=frontend -- wget -qO- -T 2 http://backend:8080   # labelled test Pod
k auth can-i list pods --as=jane -n dev              # verify
k auth can-i list pods --as=system:serviceaccount:dev:build-bot -n dev
```

CertificateSigningRequest has no generator: heredoc it ([07-07](../07-security/07-certificates-api.md)).

```bash
cat <<EOF | k apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata: {name: jane}
spec:
  request: $(base64 -w0 jane.csr)
  signerName: kubernetes.io/kube-apiserver-client
  usages: [client auth]
EOF
k certificate approve jane
k get csr jane -o jsonpath='{.status.certificate}' | base64 -d > jane.crt
```

## Cluster-level policy

```bash
k create namespace dev $do
k create quota team-a --hard=pods=10,requests.cpu=4,requests.memory=8Gi -n team-a $do
k create priorityclass high --value=1000 --description="critical" $do
k create priorityclass batch --value=500 --preemption-policy=Never --global-default=false $do   # no spec; value <= 1000000000
k create ingress web --rule="app.example.com/*=web:80" $do
```

Resources with **no generator** — PV, PVC, StorageClass, NetworkPolicy, LimitRange, DaemonSet, ReplicaSet, Gateway, HTTPRoute — start from the kubernetes.io page for that resource. A DaemonSet can be generated as a Deployment and edited: change `kind`, delete `replicas` and `strategy`. A ReplicaSet is the same, but keeps `replicas`.
