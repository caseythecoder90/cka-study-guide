# 06 — Viewing Certificate Details

A **certificate health check** on an existing cluster: find every certificate, read who it's for, who signed it and when it expires, and find the cause when a component rejects one. Where the files are depends on how the cluster was built, so start there.

---

## 1. First find out how the cluster was built

| Built | Components run as | Their flags are in | Certificates usually in |
|---|---|---|---|
| **By hand** ("the hard way") | systemd services | `/etc/systemd/system/kube-apiserver.service` (the `ExecStart` line) | Wherever the builder put them, e.g. `/var/lib/kubernetes/*.pem` |
| **kubeadm** | Static Pods in `kube-system` | `/etc/kubernetes/manifests/kube-apiserver.yaml` (the `command:` list) | `/etc/kubernetes/pki/` |

```bash
k -n kube-system get pods            # kube-apiserver-<node>, etcd-<node> ... = kubeadm
systemctl list-units 'kube*' 'etcd*' # services instead = built by hand
```

Never guess file names: read them from the component's own flags. The certificate a component **actually uses** is whatever its flag points to.

## 2. List the certificates a component uses

```bash
grep -E 'cert|key|ca' /etc/kubernetes/manifests/kube-apiserver.yaml
```

For the API server that gives the three roles it plays ([04](04-tls-in-kubernetes.md)):

| Flag | Role | kubeadm file |
|---|---|---|
| `--tls-cert-file`, `--tls-private-key-file` | Server | `pki/apiserver.crt`, `.key` |
| `--client-ca-file` | CA it trusts for client certificates | `pki/ca.crt` |
| `--etcd-certfile`, `--etcd-keyfile`, `--etcd-cafile` | Client of etcd | `pki/apiserver-etcd-client.crt`, `.key`, `pki/etcd/ca.crt` |
| `--kubelet-client-certificate`, `--kubelet-client-key` | Client of the kubelets | `pki/apiserver-kubelet-client.crt`, `.key` |

Do the same for `etcd.yaml`, `kube-controller-manager.yaml` and `kube-scheduler.yaml`.

## 3. Read each certificate

```bash
openssl x509 -in /etc/kubernetes/pki/apiserver.crt -text -noout
```

What to look at, in order:

| Field | Check |
|---|---|
| `Subject: CN=kube-apiserver` (and `O=`) | The right identity: for a client certificate, the user and group RBAC expects |
| `X509v3 Subject Alternative Name` | Server certificates: every name and IP clients use is listed |
| `Issuer: CN=kubernetes` | Signed by the CA the other side trusts (`kubernetes` = cluster CA, `etcd-ca` = etcd CA) |
| `Validity: Not After` | Not expired |
| `X509v3 Extended Key Usage` | `TLS Web Server Authentication` for servers, `TLS Web Client Authentication` for clients |

For a quick summary instead of the full dump:

```bash
openssl x509 -in /etc/kubernetes/pki/apiserver.crt -noout -subject -issuer -enddate -ext subjectAltName
openssl x509 -in /etc/kubernetes/pki/apiserver.crt -noout -checkend 0      # "will not expire" = still valid
openssl verify -CAfile /etc/kubernetes/pki/ca.crt /etc/kubernetes/pki/apiserver.crt
```

**The whole health check in one loop**, which fills in the course's spreadsheet (path, CN, O, SANs, issuer, expiry) for every certificate:

```bash
for c in $(find /etc/kubernetes/pki -name '*.crt'); do
  echo "== $c"
  openssl x509 -in "$c" -noout -subject -issuer -enddate -ext subjectAltName 2>/dev/null
done
```

On kubeadm, `kubeadm certs check-expiration` lists every certificate (including those embedded in the kubeconfig files) with its expiry date and CA.

Certificates inside a kubeconfig are base64 text, not files. Decode them first:

```bash
grep client-certificate-data /etc/kubernetes/admin.conf | awk '{print $2}' | base64 -d \
  | openssl x509 -noout -subject -issuer -enddate
```

## 4. What a kubeadm cluster looks like

What you should find (the course's table, corrected and updated):

| File | CN | O | Issuer | Valid |
|---|---|---|---|---|
| `pki/ca.crt` | `kubernetes` | | `kubernetes` (self-signed) | 10 years |
| `pki/apiserver.crt` | `kube-apiserver` | | `kubernetes` | 1 year |
| `pki/apiserver-kubelet-client.crt` | `kube-apiserver-kubelet-client` | `kubeadm:cluster-admins` | `kubernetes` | 1 year |
| `pki/etcd/ca.crt` | `etcd-ca` | | `etcd-ca` (self-signed) | 10 years |
| `pki/apiserver-etcd-client.crt` | `kube-apiserver-etcd-client` | | `etcd-ca` | 1 year |
| `pki/etcd/server.crt`, `peer.crt` | the node name | | `etcd-ca` | 1 year |
| `pki/front-proxy-ca.crt` | `front-proxy-ca` | | `front-proxy-ca` (self-signed) | 10 years |

**Errors in the course's table:**
- `apiserver-etcd-client.crt` shows Issuer **"self"**. It's signed by the **etcd CA** (`etcd-ca`); a self-signed client certificate would be rejected by etcd.
- `etcd/ca.crt` shows CN `kubernetes` and an expiry in **2017**, two years before the certificates it signed were created. kubeadm's etcd CA is `CN=etcd-ca`, valid for 10 years.
- `O=system:masters` on the API server's client certificates is from older kubeadm versions; current ones use `kubeadm:cluster-admins`.

## 5. When a component rejects a certificate: read the logs

The error names the problem: `tls: bad certificate`, `x509: certificate has expired or is not yet valid`, `x509: certificate signed by unknown authority`, `certificate is valid for X, not Y`. Where to read it depends on how the component runs, and on whether the API server is up:

| Component runs as | API server up | API server down |
|---|---|---|
| Static Pod (kubeadm) | `k -n kube-system logs etcd-controlplane` | `crictl ps -a`, then `crictl logs <container-id>` |
| systemd service | | `journalctl -u etcd.service -l` (or `-u kube-apiserver`) |

When the API server itself is broken, `kubectl` doesn't answer at all, so go straight to the container runtime:

```bash
crictl ps -a | grep -E 'kube-apiserver|etcd'     # -a includes exited containers
crictl logs <container-id>                       # the etcd or kube-apiserver container
ls /var/log/pods/                                # the same logs as files, one directory per Pod
```

**Pick the right container ID.** In the course's `crictl ps -a` output, the ID it passes to `crictl logs` (`87fc...`) belongs to `k8s_POD_etcd-master...`: the Pod's **pause** (sandbox) container, which has no logs. The etcd container is the `k8s_etcd_etcd-master...` line. Current `crictl` output has a `NAME` column (`etcd`, `kube-apiserver`) and a `POD` column, and doesn't list pause containers, which avoids this mistake.

**The course's example error, decoded:** etcd's log shows `trusted-ca = /etc/kubernetes/pki/etcd/old-ca.crt` and then `tls: bad certificate`. etcd was pointed at an old CA, so it rejects the API server's client certificate (signed by the current etcd CA). The fix: correct `--trusted-ca-file` in `etcd.yaml` to `/etc/kubernetes/pki/etcd/ca.crt`, and the kubelet restarts etcd.

| Error | Usual cause | Check |
|---|---|---|
| `certificate has expired` | `Not After` is in the past | `openssl x509 -noout -enddate`, `kubeadm certs check-expiration`; renew with `kubeadm certs renew` |
| `signed by unknown authority` / `bad certificate` | A CA flag points to the wrong CA, or the certificate was signed by a different one | Compare the certificate's `Issuer` with the CA file in the other side's flags |
| `valid for X, not Y` | Name or IP missing from the SANs | `openssl x509 -noout -ext subjectAltName` |
| `no such file or directory` | A flag points to a file that isn't there (typo, or not mounted into the static Pod) | The path in the manifest, and its `volumeMounts` |

---

## Exam angle

- **"Identify the certificate file used for the API server's connection to etcd" / "Which CA signed X?" / "When does Y expire?"**: grep the flag in the manifest, then `openssl x509 -noout -subject -issuer -enddate`.
- **"The API server is down after a change, fix it":** `crictl ps -a`, `crictl logs` on the exited `kube-apiserver` container, read the error, fix the path or CA in `/etc/kubernetes/manifests/kube-apiserver.yaml`. Give the kubelet a minute to restart it.
- **etcd vs cluster CA:** etcd and its clients use `pki/etcd/ca.crt`. Pointing an etcd flag at `pki/ca.crt` is a classic broken-cluster task.
- **Trap:** reading logs from the pause container, or running `kubectl` while the API server is down instead of going to `crictl`.

## References

- [Certificate management with kubeadm](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-certs/) — "Check certificate expiration", "Manual certificate renewal"
- [PKI certificates and requirements](https://kubernetes.io/docs/setup/best-practices/certificates/) — "All certificates" (expected CN, O and CA for each file), "Certificate paths"
- [Debugging Kubernetes nodes with crictl](https://kubernetes.io/docs/tasks/debug/debug-cluster/crictl/) — `crictl ps`, `crictl logs`
- [Kubernetes certificate health check spreadsheet](https://github.com/mmumshad/kubernetes-the-hard-way/tree/master/tools) — the course's template for recording each certificate's details
