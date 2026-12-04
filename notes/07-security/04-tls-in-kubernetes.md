# 04 — TLS in Kubernetes

Every connection inside a cluster is TLS, and almost every one is **mutual**: the server proves who it is with a **serving certificate**, and the client proves who it is with a **client certificate** ([03](03-tls-basics.md)). So a cluster needs a CA, a certificate and key for every server, and a certificate and key for every client.

This chapter maps them: who is a server, who is a client, which file each uses, and which CA signed it. The course uses generic names (`admin.crt`, `scheduler.crt`); the tables give the real kubeadm paths, which is what you'll look for on an exam node.

---

## 1. Who talks to whom

![Clients on the left: kubectl with admin.conf, kube-scheduler with scheduler.conf, kube-controller-manager with controller-manager.conf, and the kubelet as a client with kubelet-client-current.pem, all connect to the kube-apiserver. The kube-apiserver serves with apiserver.crt and itself connects as a client to etcd (apiserver-etcd-client.crt) and to the kubelets (apiserver-kubelet-client.crt). etcd serves with etcd/server.crt, signed by the etcd CA; the kubelet serves on port 10250 with /var/lib/kubelet/pki/kubelet.crt](./diagrams/02-cluster-certificates.svg)

The API server is in the middle of everything: a **server** for every component, and a **client** of etcd and of each kubelet. The kubelet is also both: a client when it reports to the API server, a server when the API server asks it for logs, `exec` or `port-forward`.

## 2. The CAs

kubeadm creates **three** CAs, each with its own key pair. A certificate is trusted only by components configured with the CA that signed it.

| CA | Files | Signs |
|---|---|---|
| **Cluster CA** (`kubernetes`) | `/etc/kubernetes/pki/ca.crt`, `ca.key` | The API server's certificates, every client of the API server, kubelet client certificates |
| **etcd CA** (`etcd-ca`) | `/etc/kubernetes/pki/etcd/ca.crt`, `ca.key` | etcd's serving and peer certificates, and the API server's client certificate for etcd |
| **Front proxy CA** | `/etc/kubernetes/pki/front-proxy-ca.crt`, `.key` | The certificate for extension API servers (the aggregation layer, e.g. metrics-server) |

The course shows one CA, then a separate one for etcd. kubeadm uses a separate etcd CA by default, so a certificate signed by the cluster CA can't talk to etcd: only clients holding an etcd-CA-signed certificate (the API server) can reach the database.

`ca.key` is the most sensitive file in the cluster: with it, anyone can mint a certificate for any user, including a cluster admin.

## 3. Serving certificates (servers)

| Server | Course name | kubeadm file | Signed by |
|---|---|---|---|
| kube-apiserver | `apiserver.crt/.key` | `/etc/kubernetes/pki/apiserver.crt`, `.key` | Cluster CA |
| etcd | `etcd-x-server.crt/.key` (`etcdserver`) | `/etc/kubernetes/pki/etcd/server.crt`, `.key` | etcd CA |
| etcd member to member | (not shown) | `/etc/kubernetes/pki/etcd/peer.crt`, `.key` | etcd CA |
| kubelet (port 10250) | `kubelet.crt/.key` | `/var/lib/kubelet/pki/kubelet.crt`, `.key` | **Self-signed** by the kubelet by default |

The API server's certificate must list **every name and IP** clients use to reach it in its Subject Alternative Names: `kubernetes`, `kubernetes.default`, `kubernetes.default.svc`, `kubernetes.default.svc.cluster.local`, the first IP of the Service range (`10.96.0.1`), the node's IP, and any load balancer address. A missing SAN is a classic "certificate is valid for X, not Y" error.

## 4. Client certificates (clients)

The certificate's **CN is the user name and O is the group**, so these certificates also decide what each component may do through RBAC.

| Client → server | Course name | kubeadm location | Identity (CN / O) |
|---|---|---|---|
| Admin (`kubectl`) → API server | `admin.crt/.key` | Embedded in `/etc/kubernetes/admin.conf` | `kubernetes-admin` / `kubeadm:cluster-admins` |
| kube-scheduler → API server | `scheduler.crt/.key` | Embedded in `/etc/kubernetes/scheduler.conf` | `system:kube-scheduler` |
| kube-controller-manager → API server | `controller-manager.crt/.key` | Embedded in `/etc/kubernetes/controller-manager.conf` | `system:kube-controller-manager` |
| kubelet → API server | `kubelet-client.crt/.key` | `/etc/kubernetes/kubelet.conf` points to `/var/lib/kubelet/pki/kubelet-client-current.pem` | `system:node:<node-name>` / `system:nodes` |
| kube-proxy → API server | `kube-proxy.crt/.key` | **No certificate** on kubeadm: it uses a ServiceAccount token | `system:serviceaccount:kube-system:kube-proxy` |
| API server → kubelet | `apiserver-kubelet-client.crt/.key` | `/etc/kubernetes/pki/apiserver-kubelet-client.crt`, `.key` | `kube-apiserver-kubelet-client` |
| API server → etcd | `apiserver-etcd-client.crt/.key` | `/etc/kubernetes/pki/apiserver-etcd-client.crt`, `.key` (etcd CA) | `kube-apiserver-etcd-client` |

Notes on the table:
- **Kubeconfig files embed the certificates.** `admin.conf`, `scheduler.conf` and `controller-manager.conf` hold the client certificate and key as base64 in `client-certificate-data` and `client-key-data`, so there's no separate `admin.crt` on disk.
- **`kubernetes-admin` is a member of `kubeadm:cluster-admins`**, which a ClusterRoleBinding maps to `cluster-admin`. Since 1.29 kubeadm also writes `super-admin.conf`, in the `system:masters` group, which bypasses RBAC entirely and can't be revoked. Keep that file off workstations.
- **The kubelet's client certificate rotates itself:** the kubelet renews it before it expires, and `kubelet-client-current.pem` is a symlink to the newest one.
- **The course's `kube-proxy.crt`** comes from building a cluster by hand ("the hard way"). kubeadm runs kube-proxy as a DaemonSet with a ServiceAccount instead.

One more key pair isn't a certificate: `/etc/kubernetes/pki/sa.key` and `sa.pub`. The API server signs ServiceAccount tokens with `sa.key`, and checks them with `sa.pub`.

## 5. Where each component is told about its files

Every component takes its certificate, key and CA as flags (or in a kubeconfig). On kubeadm these are in the static Pod manifests:

| Component | Flags | In |
|---|---|---|
| kube-apiserver, serving | `--tls-cert-file`, `--tls-private-key-file`, `--client-ca-file` (the CA it trusts for client certs) | `/etc/kubernetes/manifests/kube-apiserver.yaml` |
| kube-apiserver → etcd | `--etcd-cafile`, `--etcd-certfile`, `--etcd-keyfile` | same |
| kube-apiserver → kubelet | `--kubelet-client-certificate`, `--kubelet-client-key` | same |
| etcd | `--cert-file`, `--key-file`, `--trusted-ca-file`, `--peer-cert-file`, `--peer-key-file`, `--peer-trusted-ca-file`, `--client-cert-auth=true` | `/etc/kubernetes/manifests/etcd.yaml` |
| scheduler, controller manager | `--kubeconfig` pointing to their `.conf` file | their manifests |
| kubelet | `clientCAFile` in its config, `--kubeconfig=/etc/kubernetes/kubelet.conf` | `/var/lib/kubelet/config.yaml`, kubelet service |

```bash
ls /etc/kubernetes/pki/ /etc/kubernetes/pki/etcd/
grep -E 'cert|key|ca' /etc/kubernetes/manifests/kube-apiserver.yaml
kubeadm certs check-expiration                 # every certificate, its CA and expiry date
```

Leaf certificates last **1 year**, CAs **10 years**. `kubeadm upgrade` renews the leaf certificates; `kubeadm certs renew all` does it on demand.

---

## Exam angle

- **"Which certificate does the API server use for X?"**: read the flag in `kube-apiserver.yaml` (section 5) instead of guessing file names.
- **The API server won't start after an edit:** a wrong path in one of these flags is the usual cause. Check `crictl ps -a | grep kube-apiserver` and `crictl logs <id>`, which name the missing file.
- **etcd uses its own CA:** `etcdctl` against a kubeadm etcd needs `--cacert=/etc/kubernetes/pki/etcd/ca.crt`, not the cluster `ca.crt`.
- **Trap:** expecting `admin.crt` or `kube-proxy.crt` files on a kubeadm node. Admin, scheduler and controller manager certificates live inside their kubeconfigs; kube-proxy has none.

## References

- [PKI certificates and requirements](https://kubernetes.io/docs/setup/best-practices/certificates/) — "How certificates are used by your cluster", "Single root CA" and "All certificates" (the full list with CN, O and SANs), "Certificate paths"
- [Certificate management with kubeadm](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-certs/) — `check-expiration`, renewal, the kubeconfig files
- [Kubelet TLS bootstrapping](https://kubernetes.io/docs/reference/access-authn-authz/kubelet-tls-bootstrapping/) — how kubelets get and rotate their client certificates
