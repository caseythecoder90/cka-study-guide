# 04 — Backup and Restore Methods

Three things in a cluster are worth backing up, and each needs a different method:

| What | Holds | Back up with |
|---|---|---|
| **Resource configuration** | The manifests: Deployments, Services, ConfigMaps, ... | Keep them in Git; or export them through the API server |
| **etcd** | The whole cluster state: every object the API server has stored | `etcdctl snapshot save` |
| **Persistent volumes** | Application data | The storage system's snapshots, CSI `VolumeSnapshot`, or a tool such as Velero |

Neither of the first two contains the data inside volumes.

---

## 1. Resource configuration

**Declarative files in Git** are the best backup: `kubectl apply -f` rebuilds everything. But objects created imperatively (`kubectl create`, `kubectl run`) or edited live aren't in any file, so you can also export what the API server holds:

```bash
k get all -A -o yaml > all.yaml
```

That's the course's command, and it's **incomplete**: `all` is a short list of workload kinds (Pods, Deployments, ReplicaSets, StatefulSets, DaemonSets, Jobs, CronJobs, Services). It leaves out ConfigMaps, Secrets, PVCs, Ingresses, RBAC, CRDs and their objects. To get everything listable:

```bash
for r in $(k api-resources --verbs=list --namespaced -o name); do
  k get "$r" -A -o yaml > "backup-$r.yaml"
done
```

**Velero** (formerly Heptio Ark) does this properly: it backs up through the API server on a schedule, can include volume snapshots, and restores into the same or another cluster. On a managed cluster (EKS, GKE, AKS) you have no access to etcd, so an API-based backup is the only option.

## 2. etcd

![Backup: etcdctl snapshot save reads the running etcd static Pod and writes snapshot.db, checked with etcdutl snapshot status. Restore: etcdutl snapshot restore into /var/lib/etcd-from-backup, edit etcd.yaml so the etcd-data hostPath points there, the kubelet recreates etcd and the API server serves the restored state](./diagrams/03-etcd-backup-restore.svg)

### Back up

etcd requires TLS client certificates, so every `etcdctl` command needs the endpoint and three files. Read their paths from the etcd manifest rather than memorizing them:

```bash
grep -E 'listen-client-urls|cert-file|key-file|trusted-ca-file|data-dir' /etc/kubernetes/manifests/etcd.yaml
```

| `etcdctl` flag | Comes from the manifest's | kubeadm default |
|---|---|---|
| `--endpoints` | `--listen-client-urls` | `https://127.0.0.1:2379` |
| `--cacert` | `--trusted-ca-file` | `/etc/kubernetes/pki/etcd/ca.crt` |
| `--cert` | `--cert-file` | `/etc/kubernetes/pki/etcd/server.crt` |
| `--key` | `--key-file` | `/etc/kubernetes/pki/etcd/server.key` |

```bash
etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save /opt/backup/etcd-snapshot.db

etcdutl snapshot status /opt/backup/etcd-snapshot.db -w table   # hash, revision, keys, size
```

`ETCDCTL_API=3` is the default since etcd 3.4, so you no longer need it; it's harmless if you add it.

### Restore on a kubeadm cluster

The course shows etcd as a systemd service ("the hard way"). On a kubeadm cluster etcd is a **static Pod**, so the restore is different:

```bash
# 1. write the snapshot into a NEW data directory (etcdutl works offline: etcd's state doesn't matter)
etcdutl snapshot restore /opt/backup/etcd-snapshot.db --data-dir /var/lib/etcd-from-backup

# 2. point the etcd Pod at it: change the hostPath of the volume named etcd-data
vi /etc/kubernetes/manifests/etcd.yaml
#   volumes:
#   - hostPath:
#       path: /var/lib/etcd-from-backup     # was /var/lib/etcd
#       type: DirectoryOrCreate
#     name: etcd-data

# 3. the kubelet sees the change and recreates etcd; the API server reconnects
watch crictl ps                    # etcd and kube-apiserver restart; takes a minute
k get pods -A                      # the restored objects
```

Change only the `hostPath`. The container still mounts it at `/var/lib/etcd`, so the `--data-dir` flag inside the manifest stays as it is.

Notes:
- **Why a new directory:** restore refuses to write into an existing data directory, and creates a fresh cluster identity so the restored member can't accidentally rejoin the old cluster.
- **The documented safe order** is to stop all API servers, restore, then start them. On kubeadm, stop it by moving `kube-apiserver.yaml` out of `/etc/kubernetes/manifests/` and back afterwards. The controller manager and scheduler restart by themselves.
- **Keep the change for future upgrades:** kubeadm also records the data directory in the `kubeadm-config` ConfigMap (`etcd.local.dataDir`). Update it, or the next `kubeadm upgrade` puts the old path back.

**Corrections to the course:**

| Course | Today |
|---|---|
| `etcdctl snapshot restore`, `etcdctl snapshot status` | **Removed in etcd 3.6.** Use `etcdutl snapshot restore` / `etcdutl snapshot status` |
| `etcdutl backup` (in the course's etcdctl notes) | Also **removed in etcd 3.6**. Use snapshots |
| `systemctl stop kube-apiserver`, edit `etcd.service` | Only for etcd run as a systemd service; on kubeadm, edit the static Pod manifest |

An old `etcdctl` 3.5 still has `snapshot restore` and it works the same way, but anything current ships `etcdutl`.

## 3. Persistent volumes

Volume data lives outside the cluster's state: on a disk, NFS share or cloud volume. Back it up at the storage layer (cloud disk snapshots), with a CSI `VolumeSnapshot` if the driver supports it, or with Velero. Covered with storage in section 8.

---

## Exam angle

- **"Take a snapshot of etcd and save it to `/opt/...`":** read the four values from `etcd.yaml`, run `etcdctl ... snapshot save`, check with `etcdutl snapshot status`. Use the exact path the task gives.
- **"Restore from snapshot X":** `etcdutl snapshot restore X --data-dir <new dir>`, then change the `etcd-data` `hostPath` in `etcd.yaml`. Verify with `k get pods -A` once the API server is back.
- **Where to run it:** on the control plane node (`ssh` if needed). Check `etcdctl version` and `etcdutl version`.
- **Traps:** missing a cert flag (the command hangs, then fails with a TLS or deadline error); changing `--data-dir` instead of the `hostPath`; restoring into `/var/lib/etcd` itself; editing etcd.yaml while it's half-written and the API server never comes back (check `crictl ps -a` and `crictl logs` for etcd).

## References

- [Operating etcd clusters for Kubernetes](https://kubernetes.io/docs/tasks/administer-cluster/configure-upgrade-etcd/) — "Backing up an etcd cluster" (the `snapshot save` command with TLS flags), "Restoring an etcd cluster" (the static Pod `hostPath` change)
- [etcd disaster recovery](https://etcd.io/docs/v3.6/op-guide/recovery/) — `etcdutl snapshot restore` and its flags
- [Velero](https://velero.io/docs/) — API-based cluster backup with volume snapshots
- [Backing up and restoring etcd](https://www.youtube.com/watch?v=qRPNuT080Hk) — the video the course links
