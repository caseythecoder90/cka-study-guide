# 05 — Generating Certificates

How to create the cluster's certificates by hand with `openssl`: first the CA, then a client certificate per component, then the serving certificates. kubeadm does all of this for you, so on the exam you'll rarely generate a whole PKI. But you will create a user's key and CSR, read certificates, and fix a component pointed at the wrong file, and all of that relies on knowing what each step produces.

Other tools do the same job: `easyrsa`, `cfssl`, and inside a cluster cert-manager. This chapter uses `openssl`, which is on every node.

Every certificate goes through the same three steps:

| Step | Command | Produces |
|---|---|---|
| 1. Key pair | `openssl genrsa -out x.key 2048` | The private key (the public key is derived from it) |
| 2. Signing request | `openssl req -new -key x.key -subj "/CN=..." -out x.csr` | The public key + the identity being requested |
| 3. Signature | `openssl x509 -req -in x.csr -CA ca.crt -CAkey ca.key -out x.crt` | The certificate, signed by the CA |

---

## 1. The CA signs its own certificate

The CA is the root of trust, so nobody above it can sign for it: it **signs its own certificate with its own key** (self-signed: Issuer = Subject). That's fine, because trust in it doesn't come from the signature. It comes from distributing `ca.crt` to every component and telling each one to trust it.

```bash
openssl genrsa -out ca.key 2048
openssl req -x509 -new -key ca.key -subj "/CN=KUBERNETES-CA" -days 3650 -out ca.crt
```

`req -x509` creates the key's request and signs it in one step, and marks the certificate as a CA (`CA:TRUE`).

**The course's version doesn't work with current OpenSSL.** It signs with `openssl x509 -req -in ca.csr -signkey ca.key -out ca.crt`. Tested with OpenSSL 3.5, that certificate:
- has **no `CA:TRUE`** extension, so `openssl verify` refuses every certificate signed by it (`invalid CA certificate`);
- is valid for **30 days**, the default when `-days` is missing.

## 2. Who holds `ca.key`, and where signing happens

Your question: the signing command passes `-CAkey ca.key`, the CA's **private** key, so how can a user run it?

**They don't.** The three steps are done by **two different parties**:

![The requester runs openssl genrsa to create jane.key, which never leaves their machine, then openssl req -new to create jane.csr with the public key and CN/O. Only the CSR goes to whoever holds ca.key: either an admin running openssl x509 -req -CA -CAkey on a machine that has ca.key, or, in a cluster, the kube-controller-manager signing approved CertificateSigningRequests with --cluster-signing-key-file=pki/ca.key. The signed jane.crt comes back and is used with jane.key](./diagrams/03-csr-signing-flow.svg)

1. The **requester** creates their own key and a CSR. The key never leaves their machine.
2. They send only the **CSR** (it contains just their public key and requested name, nothing secret).
3. **Whoever holds `ca.key`** signs it and sends back the certificate.

In the lecture, one admin plays both parts because they're building the whole cluster themselves on a secure machine.

**Is there a CA process running in the cluster?** Not a separate CA server. On kubeadm the CA is just two files on the control plane nodes, `/etc/kubernetes/pki/ca.crt` and `ca.key`. The **kube-controller-manager** loads them (`--cluster-signing-cert-file`, `--cluster-signing-key-file`) and acts as the cluster's CA: you submit a CSR as a `CertificateSigningRequest` object, an admin approves it, and the controller manager signs it. That's the **Certificates API**, the next chapter, and it's how you create users on the exam.

Because `ca.key` can sign a certificate for anyone, including a cluster admin, it should exist only on the control plane nodes, readable only by root.

## 3. Client certificates: CN is the user, O is the group

The API server takes the **user name from the CN** and the **groups from O (Organization)**. RBAC then decides what that user and those groups may do.

```bash
openssl genrsa -out admin.key 2048
openssl req -new -key admin.key -subj "/CN=kube-admin/O=system:masters" -out admin.csr
openssl x509 -req -in admin.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 -out admin.crt
```

The group is what makes this an admin. The lecture first creates the certificate with only a CN, then comes back and adds the group: without one, `kube-admin` is an ordinary user with no permissions at all.

**The slide writes `OU=system:masters`. That's wrong: Kubernetes reads groups from `O`, not `OU`.** With `OU`, the certificate authenticates as `kube-admin` but has no groups, and every request is forbidden.

`system:masters` is a special group that bypasses authorization entirely. That's fine for learning; real clusters avoid it: kubeadm's `admin.conf` uses the group `kubeadm:cluster-admins`, which RBAC maps to `cluster-admin` and which can be revoked ([04](04-tls-in-kubernetes.md)).

The system components need **exact names**, because Kubernetes' built-in RBAC bindings refer to them:

| Component | `-subj` | Why exactly this |
|---|---|---|
| kube-scheduler | `/CN=system:kube-scheduler` | Bound to the `system:kube-scheduler` ClusterRole |
| kube-controller-manager | `/CN=system:kube-controller-manager` | Bound to `system:kube-controller-manager` |
| kube-proxy | `/CN=system:kube-proxy` | Bound to `system:node-proxier` |
| kubelet on node01 (client) | `/CN=system:node:node01/O=system:nodes` | The Node authorizer only lets `system:node:<name>` in `system:nodes` act for that node |

The slides show the names in capitals with spaces ("SYSTEM: KUBE_SCHEDULER", "KUBE-PROXY"). The real values are lowercase with no spaces, as above. Get one character wrong and the component authenticates fine but is forbidden from everything.

## 4. Using a client certificate

```bash
curl https://kube-apiserver:6443/api/v1/pods --key admin.key --cert admin.crt --cacert ca.crt
```

`--cacert ca.crt` is how the client checks the **server's** certificate. Every component needs a copy of `ca.crt` for this, just as browsers ship with root certificates. In practice the three files go into a kubeconfig instead of on the command line:

```yaml
apiVersion: v1
kind: Config
clusters:
- name: kubernetes
  cluster:
    certificate-authority: ca.crt
    server: https://kube-apiserver:6443
users:
- name: kubernetes-admin
  user:
    client-certificate: admin.crt
    client-key: admin.key
```

(Kubeconfig files get their own chapter.)

## 5. Serving certificates: the names clients use (SANs)

A client accepts a server's certificate only if the **name or IP it connected to** is in the certificate's Subject Alternative Names. The API server is reached by many names (Pods use the `kubernetes` Service, nodes use an IP, admins a DNS name or load balancer), so its certificate must list all of them:

| SAN | Used by |
|---|---|
| `kubernetes`, `kubernetes.default`, `kubernetes.default.svc`, `kubernetes.default.svc.cluster.local` | Pods calling the API through the `kubernetes` Service |
| `10.96.0.1` | The `kubernetes` Service's ClusterIP (first IP of the Service range) |
| The control plane node's IP and hostname | kubelets, kube-proxy, admins |
| A load balancer's DNS name or IP | Clients of an HA control plane |

`-subj` can't express SANs, so they go in a config file used twice, once for the CSR and once when signing. See [`examples/certificates/apiserver-openssl.cnf`](../../examples/certificates/apiserver-openssl.cnf):

```bash
openssl genrsa -out apiserver.key 2048
openssl req -new -key apiserver.key -subj "/CN=kube-apiserver" -config apiserver-openssl.cnf -out apiserver.csr
openssl x509 -req -in apiserver.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 \
  -extfile apiserver-openssl.cnf -extensions v3_req -out apiserver.crt
openssl x509 -in apiserver.crt -noout -ext subjectAltName      # check every name is there
```

Fixes to the slide's config: it sets only `keyUsage = nonRepudiation`, which isn't a valid use for a TLS server key. A serving certificate needs `keyUsage = digitalSignature, keyEncipherment` and `extendedKeyUsage = serverAuth`, as in the example file. (The slide's command also misspells `apiserrver.key`.)

The API server also needs **client** certificates of its own, for the connections it opens: `apiserver-etcd-client` (to etcd) and `apiserver-kubelet-client` (to the kubelets). The flags that point to all of these are in [04](04-tls-in-kubernetes.md), section 5.

## 6. etcd: why each member has two certificate pairs

The etcd slide shows one member holding `etcdserver.crt/.key` **and** `etcdpeer1.crt/.key`, and the other members holding `etcdpeer2`, and so on. That's because each etcd member has **two jobs**, on two ports:

| Job | Port | Talks to | Certificate | Flags |
|---|---|---|---|---|
| **Serve clients** | 2379 | The API server, `etcdctl` | Server certificate (`etcdserver.crt`; kubeadm `pki/etcd/server.crt`) | `--cert-file`, `--key-file`, `--trusted-ca-file`, `--client-cert-auth=true` |
| **Replicate with the other members** | 2380 | The other etcd members | Peer certificate (`etcdpeer1.crt`; kubeadm `pki/etcd/peer.crt`) | `--peer-cert-file`, `--peer-key-file`, `--peer-trusted-ca-file`, `--peer-client-cert-auth=true` |

So "peer1" is the same member seen from the other members' side. In a 3-member cluster, **every** member has its own pair of each: member 1 has a server and a peer certificate, member 2 has a server and a peer certificate, and so on. Each one's SANs list that member's own hostname and IP. The slide draws the server pair on one member only, which makes it look like a separate machine.

The peer certificate is used in both directions: as a server certificate when another member connects in, and as a client certificate when this member connects out (mutual TLS between members).

The slide's `etcd.yaml` mixes placeholder paths (`/path-to-certs/etcdpeer1.crt`) with real kubeadm ones (`/etc/kubernetes/pki/etcd/peer.key`). On a kubeadm node they're all under `/etc/kubernetes/pki/etcd/`.

## 7. kubelets: one pair per node

Each node's kubelet needs:
- **A serving certificate** for port 10250, named after the node (`CN=node01`, SANs with its hostname and IP), configured in its `KubeletConfiguration` with `tlsCertFile` and `tlsPrivateKeyFile`, and `authentication.x509.clientCAFile` for checking the API server.
- **A client certificate** for talking to the API server, `CN=system:node:node01`, `O=system:nodes`.

The lecture's slides title these "Kubectl Nodes" and print "KUBECTL" on the certificate: both mean the **kubelet**.

Doing this by hand for every node doesn't scale, so real clusters don't: kubeadm's **TLS bootstrapping** lets a new kubelet request its own client certificate through the Certificates API, and the kubelet then **rotates** it before it expires.

## 8. Run the whole thing

[`examples/certificates/gen-certs.sh`](../../examples/certificates/gen-certs.sh) builds the CA, the five client certificates (admin, scheduler, controller manager, kube-proxy, node01) and the API server's certificate with SANs, then verifies each one. Run it in an empty directory, then inspect the results with `openssl x509 -in <file> -noout -text`.

---

## Exam angle

- **You won't build a PKI**, but you will create a **user's key and CSR**: `openssl genrsa` + `openssl req -new -subj "/CN=<user>/O=<group>"`. The signing then goes through the Certificates API (next chapter).
- **Groups go in `O`**, never `OU`. The user name in CN is exactly what RBAC bindings must match.
- **A component suddenly forbidden** after a certificate change: check its CN and O with `openssl x509 -noout -subject` against the names in section 3.
- **"Certificate is valid for X, not Y"**: the name or IP used isn't in the server's SANs.

## References

- [Certificates](https://kubernetes.io/docs/tasks/administer-cluster/certificates/) — "openssl": the CA, CSR config file with SANs and signing commands, step by step
- [PKI certificates and requirements](https://kubernetes.io/docs/setup/best-practices/certificates/) — "All certificates": every certificate with its CN, O, CA and SANs
- [Authenticating](https://kubernetes.io/docs/reference/access-authn-authz/authentication/) — "X509 client certificates": CN as user name, O as groups
