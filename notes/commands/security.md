# Security commands

Chapters: [07-01 Kubernetes security primitives](../07-security/01-kubernetes-security-primitives.md), [07-02 Authentication](../07-security/02-authentication.md), [07-03 TLS basics](../07-security/03-tls-basics.md), [07-04 TLS in Kubernetes](../07-security/04-tls-in-kubernetes.md), [07-05 Generating certificates](../07-security/05-generating-certificates.md).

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
