# Security commands

Chapters: [07-01 Kubernetes security primitives](../07-security/01-kubernetes-security-primitives.md), [07-02 Authentication](../07-security/02-authentication.md), [07-03 TLS basics](../07-security/03-tls-basics.md), [07-04 TLS in Kubernetes](../07-security/04-tls-in-kubernetes.md), [07-05 Generating certificates](../07-security/05-generating-certificates.md), [07-06 Viewing certificate details](../07-security/06-viewing-certificate-details.md), [07-07 Certificates API](../07-security/07-certificates-api.md).

## What the API server uses

```bash
grep -E 'authorization-mode|client-ca-file|token-auth-file|oidc|authentication' /etc/kubernetes/manifests/kube-apiserver.yaml
ls /etc/kubernetes/pki/                        # cluster CA and component certificates
```

## Who am I, what may I do

```bash
k auth whoami                                  # user name and groups as the API server sees them
k auth can-i create deployments                # yes / no
k auth can-i --list                            # everything allowed in this namespace
k auth can-i get pods --as jane                # check for another user
k auth can-i get pods --as system:serviceaccount:dev:builder
```

## Static token file

```bash
# CSV: token,user,uid[,"group1,group2"]; API server flag + volumeMount + hostPath volume
grep token-auth-file /etc/kubernetes/manifests/kube-apiserver.yaml
curl -k https://<control-plane-ip>:6443/api/v1/namespaces/default/pods -H "Authorization: Bearer <token>"
k config set-credentials user10 --token=<token>
k get pods --user=user10
```

## Users vs ServiceAccounts

```bash
k create serviceaccount builder                # ServiceAccounts are objects
k get serviceaccounts -A
# users are not: there is no "k create user" or "k get users"
```

## openssl: keys, CSRs, certificates

```bash
openssl genrsa -out my-bank.key 2048                    # private key
openssl rsa -in my-bank.key -pubout -out my-bank.pub    # public key from it
openssl req -new -key my-bank.key -out my-bank.csr -subj "/CN=my-bank.com" \
  -addext "subjectAltName=DNS:my-bank.com,DNS:www.my-bank.com"
openssl req -in my-bank.csr -noout -text

openssl genrsa -out ca.key 2048
openssl req -x509 -new -key ca.key -subj "/CN=MY-CA" -days 3650 -out ca.crt          # self-signed CA
openssl x509 -req -in my-bank.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 \
  -copy_extensions copy -out my-bank.crt                                             # sign the CSR

openssl x509 -in my-bank.crt -noout -text               # all fields
openssl x509 -in my-bank.crt -noout -subject -issuer -enddate -ext subjectAltName
openssl verify -CAfile ca.crt my-bank.crt
openssl s_client -connect my-bank.com:443 -showcerts    # what a live server presents
head -1 file.pem                                        # BEGIN CERTIFICATE / PRIVATE KEY / PUBLIC KEY / CERTIFICATE REQUEST
```

## SSH keys

```bash
ssh-keygen -t ed25519
ssh-copy-id user1@server1                               # adds the .pub to ~/.ssh/authorized_keys
ssh -i ~/.ssh/id_ed25519 user1@server1
```

## The cluster's certificates (kubeadm)

```bash
ls /etc/kubernetes/pki/ /etc/kubernetes/pki/etcd/
grep -E 'cert|key|ca' /etc/kubernetes/manifests/kube-apiserver.yaml   # which file for which connection
grep -E 'cert|key|ca' /etc/kubernetes/manifests/etcd.yaml
kubeadm certs check-expiration                                         # every certificate, CA, expiry
grep client-certificate-data /etc/kubernetes/admin.conf | awk '{print $2}' | base64 -d \
  | openssl x509 -noout -subject                                       # CN/O of a kubeconfig's embedded cert
ls -l /var/lib/kubelet/pki/                                            # kubelet serving + rotating client certs
```

## Generate a cluster PKI by hand

Full script: [`examples/certificates/gen-certs.sh`](../../examples/certificates/gen-certs.sh).

```bash
# CA: self-signed, CA:TRUE, 10 years
openssl genrsa -out ca.key 2048
openssl req -x509 -new -key ca.key -subj "/CN=KUBERNETES-CA" -days 3650 -out ca.crt

# client certificate: CN = user, O = group (never OU)
openssl genrsa -out admin.key 2048
openssl req -new -key admin.key -subj "/CN=kube-admin/O=system:masters" -out admin.csr
openssl x509 -req -in admin.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 -out admin.crt

# serving certificate with SANs from a config file
openssl req -new -key apiserver.key -subj "/CN=kube-apiserver" -config apiserver-openssl.cnf -out apiserver.csr
openssl x509 -req -in apiserver.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 \
  -extfile apiserver-openssl.cnf -extensions v3_req -out apiserver.crt

curl https://<api>:6443/api/v1/pods --key admin.key --cert admin.crt --cacert ca.crt
```

## Certificate health check

```bash
k -n kube-system get pods                        # static Pods = kubeadm; else systemctl list-units 'kube*'
grep -E 'cert|key|ca' /etc/kubernetes/manifests/kube-apiserver.yaml
openssl x509 -in /etc/kubernetes/pki/apiserver.crt -text -noout
openssl x509 -in <crt> -noout -subject -issuer -enddate -ext subjectAltName
openssl x509 -in <crt> -noout -checkend 0        # still valid?
openssl verify -CAfile /etc/kubernetes/pki/ca.crt <crt>
for c in $(find /etc/kubernetes/pki -name '*.crt'); do echo "== $c"; openssl x509 -in "$c" -noout -subject -issuer -enddate; done
kubeadm certs check-expiration
```

## Logs when a component rejects a certificate

```bash
k -n kube-system logs etcd-controlplane          # API server up
crictl ps -a | grep -E 'kube-apiserver|etcd'     # API server down: the etcd/kube-apiserver container, not the pause one
crictl logs <container-id>
ls /var/log/pods/
journalctl -u etcd.service -l                    # components run as systemd services
```

## Certificates API: create a user

Manifest: [`examples/certificates/csr-jane.yaml`](../../examples/certificates/csr-jane.yaml).

```bash
openssl genrsa -out jane.key 2048
openssl req -new -key jane.key -subj "/CN=jane/O=dev-team" -out jane.csr
cat <<EOF | k apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: jane
spec:
  request: $(base64 -w0 jane.csr)
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 86400
  usages:
  - client auth
EOF
k get csr                                                            # Pending
k get csr jane -o jsonpath='{.spec.request}' | base64 -d | openssl req -noout -subject   # check before approving
k certificate approve jane                                           # or: k certificate deny jane
k get csr jane -o jsonpath='{.status.certificate}' | base64 -d > jane.crt
k create rolebinding jane-developer --role=developer --user=jane -n dev
k config set-credentials jane --client-key=jane.key --client-certificate=jane.crt --embed-certs=true
k config set-context jane --cluster=kubernetes --user=jane
k --context jane auth whoami
grep cluster-signing /etc/kubernetes/manifests/kube-controller-manager.yaml   # the CA it signs with
```

## API groups and raw API access

Chapter: [07-09](../07-security/09-api-groups.md).

```bash
k api-resources | grep -i <kind>                # APIVERSION: group before the "/", none = core ("")
k api-resources --api-group=apps                # one group
k api-resources --api-group=''                  # core group only
k api-resources -o wide                         # + VERBS
k get deploy -v=6                               # the REST path kubectl calls
k get --raw /                                   # every top-level path
k get --raw /apis | jq -r '.groups[].name'      # every named group
k get --raw /apis/apps/v1 | jq -r '.resources[].name'
k auth can-i list deployments.apps --as <user> -n <ns>   # resource.group removes doubt
```

```bash
curl -k https://localhost:6443/version          # anonymous: works (system:public-info-viewer)
curl -k https://localhost:6443/                 # anonymous: 403
curl https://localhost:6443/apis --cacert /etc/kubernetes/pki/ca.crt --cert admin.crt --key admin.key
k proxy &                                       # 127.0.0.1:8001, uses kubeconfig credentials
curl http://localhost:8001/apis/apps/v1/deployments
kill %1
```

## Authorization

Chapter: [07-10](../07-security/10-authorization.md).

```bash
grep authorization-mode /etc/kubernetes/manifests/kube-apiserver.yaml   # kubeadm: Node,RBAC
ps -ef | grep kube-apiserver | grep -o 'authorization-mode=[^ ]*'
k auth can-i delete nodes --as developer
k auth can-i list pods --as jane --as-group dev-users -n dev
k auth can-i --list --as system:serviceaccount:dev:bot -n dev
openssl x509 -in jane.crt -noout -subject         # O= are the groups
openssl req -new -key jane.key -subj "/CN=jane/O=dev-users" -out jane.csr   # put a user in a group
```

## RBAC: Roles and RoleBindings

Chapter: [07-11](../07-security/11-rbac.md).

```bash
k create role developer -n dev --verb=get,list,watch,create,update,delete --resource=pods
k create role developer -n dev --verb=get,list --resource=pods $do > role.yaml   # different verbs per resource: add a rule, apply
k create rolebinding devuser-developer-binding -n dev --role=developer --user=dev-user
k create rolebinding bot-dev -n dev --role=developer --serviceaccount=dev:bot --group=dev-users
k get rolebindings -A -o wide                       # ROLE, USERS, GROUPS, SERVICEACCOUNTS
k describe role developer -n dev
k describe rolebinding devuser-developer-binding -n dev
k auth can-i create pods -n dev --as dev-user
k auth can-i --list -n dev --as dev-user
k get pods -n dev --field-selector=metadata.name=blue --as dev-user   # list with resourceNames
k edit role developer -n dev                        # live immediately
k replace --force -f binding.yaml                   # new roleRef: binding must be recreated
```

## ClusterRoles and ClusterRoleBindings

Chapter: [07-12](../07-security/12-cluster-roles.md).

```bash
k api-resources --namespaced=false                     # what needs a ClusterRole
k create clusterrole node-admin --verb=get,list,watch,create,delete --resource=nodes
k create clusterrolebinding michelle-node-admin --clusterrole=node-admin --user=michelle
k create clusterrole storage-admin --verb=get,list,watch,create,delete --resource=persistentvolumes,storageclasses
k create rolebinding dev-view -n dev --clusterrole=view --group=dev-users   # ClusterRole in one namespace
k create clusterrole healthz --verb=get --non-resource-url=/healthz
k get clusterrolebindings -o wide | grep cluster-admin
k get clusterroles --no-headers | wc -l
k auth can-i list nodes --as michelle
k auth can-i list pods -A --as michelle
```

## ServiceAccounts

Chapter: [07-13](../07-security/13-service-accounts.md).

```bash
k create sa dashboard-sa -n default
k get sa -n default
k set serviceaccount deploy/web dashboard-sa -n default            # Deployment template: rolls out
k get pod <pod> -o jsonpath='{.spec.serviceAccountName}'
k create rolebinding dashboard-sa-read -n default --role=pod-reader --serviceaccount=default:dashboard-sa
k auth can-i list pods -n default --as system:serviceaccount:default:dashboard-sa
k create token dashboard-sa -n default --duration 2h > /tmp/token
k exec <pod> -- ls /var/run/secrets/kubernetes.io/serviceaccount   # token ca.crt namespace
k exec <pod> -- cat /var/run/secrets/kubernetes.io/serviceaccount/token
curl -k https://<cp-ip>:6443/api/v1/namespaces/default/pods -H "Authorization: Bearer $(cat /tmp/token)"
k get secret <sa-token-secret> -o jsonpath='{.data.token}' | base64 -d   # long-lived Secret token
```

## Image security: private registries

Chapter: [07-14](../07-security/14-image-security.md).

```bash
k create secret docker-registry regcred -n dev --docker-server=registry.example.com \
  --docker-username=registry-user --docker-password='s3cret'
k patch serviceaccount default -n dev -p '{"imagePullSecrets": [{"name": "regcred"}]}'   # every new Pod using it
k explain pod.spec.imagePullSecrets
k describe pod web -n dev | tail -20                        # ErrImagePull / ImagePullBackOff reason
k get secret regcred -n dev -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d
k set image deploy/web app=registry.example.com/apps/internal-app:1.4 -n dev
crictl pull --creds registry-user:'s3cret' registry.example.com/apps/internal-app:1.4   # on the node
crictl images | grep internal-app
```

## Container users and capabilities

Chapter: [07-15](../07-security/15-docker-security.md).

```bash
k exec <pod> -- id                                    # which UID/GID the container runs as
k exec <pod> -- ps                                    # PID 1 inside the container
k exec <pod> -- grep Cap /proc/1/status               # CapEff = effective capabilities (hex)
capsh --decode=00000000a80425fb                       # hex -> names (the 14 defaults)
ps -ef | grep '<command>'                             # on the node: the same process, host PID
crictl ps --name <container> -q | xargs crictl inspect | grep '"pid"'
docker run --user=1001 --cap-drop ALL --cap-add NET_BIND_SERVICE nginx   # Docker equivalents
```

## Security contexts

Chapter: [07-16](../07-security/16-security-contexts.md).

```bash
k explain pod.spec.securityContext                      # Pod-level fields
k explain pod.spec.containers.securityContext           # container-level fields (capabilities here)
k run web --image=busybox $do -- sleep 3600 > web.yaml  # then add securityContext blocks
k replace --force -f web.yaml                           # most fields can't change on a running Pod
k exec web -- id
k exec web -- grep Cap /proc/1/status
k exec web -- touch /test                               # Read-only file system?
k get pod web -o jsonpath='{.spec.containers[0].securityContext}'
k label ns dev pod-security.kubernetes.io/enforce=restricted
k get ns --show-labels | grep pod-security
```

## NetworkPolicies

Chapter: [07-17](../07-security/17-network-policies.md). No generator: copy YAML from the docs page.

```bash
k get pods -n kube-system | grep -Ei 'calico|cilium|flannel'   # does the CNI enforce policies?
k get netpol -A
k describe netpol <name> -n <ns>                 # how rules were read (AND vs OR)
k get pods -n <ns> --show-labels
k get ns --show-labels                           # kubernetes.io/metadata.name=<ns>
k explain networkpolicy.spec.ingress.from
k -n <ns> run t --rm -it --image=busybox --restart=Never --labels=app=frontend -- wget -qO- -T 2 http://backend:8080
k -n <ns> exec deploy/frontend -- nc -zv -w 2 backend 8080   # timeout = blocked, refused = allowed but closed
k -n <ns> exec deploy/frontend -- nslookup backend           # DNS after an egress deny
```
