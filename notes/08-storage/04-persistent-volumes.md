# 04 — PersistentVolumes (PV)

With the volumes in [03](03-volumes.md), storage details (server, path, disk ID) sit in every Pod spec. Every developer has to know them, and a change means editing every Pod. **PersistentVolumes** split that job in two:

| Object | Who writes it | Says | Scope |
|---|---|---|---|
| **PersistentVolume (PV)** | Administrator, or a provisioner automatically | "This piece of storage exists": size, access modes, where it is | **Cluster** |
| **PersistentVolumeClaim (PVC)** | Developer | "I need this much, with this access" | Namespace |

Kubernetes finds a PV that satisfies the claim and **binds** them. The Pod only names the claim.

![In the developer's namespace, a Pod uses the PersistentVolumeClaim mysql-pvc, which asks for 1Gi ReadWriteOnce. The claim is bound one to one to PersistentVolume pv-vol1 (1Gi, RWO, Retain) on the cluster-scoped administrator's side. Another PersistentVolume, pv-vol2 (10Gi, RWX), is still Available. Both PVs point at real storage: an NFS export, cloud disk or node directory](./diagrams/05-pod-pvc-pv.svg)

A PV is **a record that points at storage**, not the storage itself. Creating one doesn't create a disk or a directory's contents, and it lives independently of any Pod: delete the Pod and the PV, claim and data all stay.

**One PV serves one claim.** Binding is 1:1 and the claim gets the *whole* PV: a 1Gi claim bound to a 10Gi PV leaves nothing for anyone else.

---

## 1. Creating a PV

```yaml
apiVersion: v1
kind: PersistentVolume
metadata:
  name: pv-vol1                      # no namespace
spec:
  capacity:
    storage: 1Gi
  accessModes:
  - ReadWriteOnce
  persistentVolumeReclaimPolicy: Retain
  storageClassName: manual           # only claims with the same class can bind
  hostPath:                          # the storage itself: exactly one type
    path: /tmp/data
```

| Field | Notes |
|---|---|
| `capacity.storage` | Used for matching. **Not enforced** for `hostPath` and NFS: a 1Gi PV can hold more |
| `accessModes` | A list: the modes this storage supports (section 2) |
| `persistentVolumeReclaimPolicy` | What happens when the claim is deleted (section 3). Default for a PV you write: `Retain` |
| `storageClassName` | Must equal the claim's. Any string works: a StorageClass object with that name doesn't have to exist. Omitted = no class |
| `volumeMode` | `Filesystem` (default) or `Block` (a raw device) |
| `mountOptions` | For NFS, iSCSI and CSI, e.g. `["nfsvers=4.1"]` |
| `nodeAffinity` | Which nodes can reach it. Required for `local` |

There's no `kubectl create pv`. Copy the YAML from the docs tutorial in References. The storage section changes per type:

```yaml
  nfs:
    server: nfs.example.com
    path: /exports/data
```

```yaml
  csi:                               # an existing cloud disk, through its CSI driver
    driver: ebs.csi.aws.com
    volumeHandle: vol-0123456789abcdef0
    fsType: ext4
```

Writing PVs by hand is **static** provisioning. With a **StorageClass**, a CSI driver creates the PV when a claim appears (**dynamic** provisioning): a later chapter.

## 2. Access modes

An access mode says **how many nodes (or Pods) can mount the volume, and whether they can write**.

![ReadWriteOnce: one node, read-write; Pod A and Pod B on node 1 can both read and write, Pod C on node 2 can't attach. ReadWriteOncePod: one Pod, read-write; Pod A on node 1 has it, Pod B on the same node and Pod C on node 2 stay Pending. ReadOnlyMany: Pods on many nodes read. ReadWriteMany: Pods on many nodes read and write](./diagrams/06-access-modes.svg)

| Mode | Short | Meaning | Typical storage |
|---|---|---|---|
| `ReadWriteOnce` | RWO | Read-write by **one node**. Several Pods can share it if they're all on that node | Cloud disks (EBS, Azure Disk), `hostPath`, `local` |
| `ReadOnlyMany` | ROX | Read-only by many nodes | NFS, a disk full of shared data |
| `ReadWriteMany` | RWX | Read-write by many nodes at once | NFS, CephFS, EFS, Azure Files |
| `ReadWriteOncePod` | RWOP | Read-write by **one Pod** in the whole cluster. CSI drivers only | A database that must never have two writers |

What trips people up:

- **"Once" counts nodes, not Pods.** RWO doesn't stop two Pods on one node from writing. Only RWOP does.
- **It's a claim about the storage, not a feature you switch on.** Writing `ReadWriteMany` on a cloud disk's PV doesn't make the disk shareable.
- **It doesn't make a mount read-only.** Modes are used for matching and attaching. To stop writes, set `readOnly: true` in the Pod.
- **One mode at a time.** A PV may list several, but it's mounted with one.
- **RWO with a multi-replica Deployment:** Pods on a second node hang in `ContainerCreating` with `Multi-Attach error`. Use RWX storage, or a StatefulSet with one volume per Pod.

## 3. Lifecycle and reclaim policy

| STATUS | Meaning |
|---|---|
| `Available` | Free, waiting for a claim |
| `Bound` | Taken by one claim (CLAIM column: `namespace/name`) |
| `Released` | Its claim was deleted, but the PV still remembers it. **Not reusable yet** |
| `Failed` | Automatic cleanup failed: `k describe pv` for the reason |

`persistentVolumeReclaimPolicy` decides what happens when the claim is deleted:

| Policy | The PV | The data | Default for |
|---|---|---|---|
| `Retain` | Stays, `Released` | Kept | PVs you write yourself |
| `Delete` | Deleted | **Deleted with the disk** | Dynamically provisioned PVs |
| `Recycle` | Wiped and `Available` again | Deleted | Deprecated: don't use |

**Change it on a live PV**, to protect data before someone deletes the claim:

```bash
k patch pv pv-vol1 -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'
```

**Reuse a `Released` PV:** remove its memory of the old claim. The old data is still there, so clean it first if the next user shouldn't see it.

```bash
k patch pv pv-vol1 --type=json -p '[{"op":"remove","path":"/spec/claimRef"}]'
k get pv pv-vol1                     # Available
```

**Deleting a PV that's still bound** leaves it in `Terminating` until its claim is gone: a finalizer protects it.

## 4. Commands and troubleshooting

```bash
k get pv                             # CAPACITY, ACCESS MODES, RECLAIM POLICY, STATUS, CLAIM, STORAGECLASS
k get pv --sort-by=.spec.capacity.storage
k describe pv pv-vol1                # Source (where the storage is), Claim, Message
k explain pv.spec
k get pv pv-vol1 -o jsonpath='{.spec.claimRef.namespace}/{.spec.claimRef.name}'
```

| Symptom | Cause |
|---|---|
| PV stays `Available` although a claim exists | Class, access mode or size doesn't match. Compare `k get pv` with `k describe pvc` |
| PV `Released`, new claim `Pending` | Remove `claimRef` (section 3) |
| PV `Failed`: `host_path deleter only supports /tmp/.+` | Policy `Delete` on a `hostPath` PV outside `/tmp`. Use `Retain` |
| PV created fine, Pod gets `FailedMount` | The PV's server, path or disk ID is wrong. Creating a PV doesn't check them |
| Can't edit the PV's path | The source is immutable: delete and recreate the PV (with `Retain`, the data stays) |

## 5. Corrections to the slides

| Slide or lecture | Correct |
|---|---|
| Users "carve out pieces" of one large volume; the drawing shows many PVCs inside one PV | Binding is 1:1. The pool is **many PVs**, and each claim takes one whole PV |
| Three access modes | Four: `ReadWriteOncePod` is stable since 1.29 |
| `awsElasticBlockStore` in a PV | The built-in driver was removed in 1.27. Write new PVs with `csi:` and `driver: ebs.csi.aws.com` ([02](02-container-storage-interface.md#4-in-tree-drivers-that-are-gone)) |
| No `storageClassName` in the example | Valid, but on a cluster with a **default** StorageClass, a claim without a class is given the default and then won't match this PV. Set the same class on both |

---

## Exam angle

- **"Create a PV `pv-x`, 1Gi, ReadWriteOnce, hostPath `/data`, class `manual`":** copy the tutorial's YAML and change the values. Check `k get pv` shows `Available`.
- **Spelling:** `persistentVolumeReclaimPolicy`, `ReadWriteOnce`, `Gi` (not `GB`). `k explain pv.spec` lists the fields.
- **"Make the released volume usable again without losing data":** remove `claimRef`, don't delete the PV.
- **"Make sure the data survives deleting the claim":** patch the policy to `Retain` **before** deleting the PVC.
- **Trap:** using `-n` or a `namespace` for a PV. It's cluster-scoped.

## References

- [Persistent Volumes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/) — "Access Modes" (including the table by plugin), "Reclaiming", "Reserving a PersistentVolume"
- [Configure a Pod to Use a PersistentVolume for Storage](https://kubernetes.io/docs/tutorials/configuration/configure-persistent-volume-storage/) — copy-ready PV, PVC and Pod YAML
- [Change the Reclaim Policy of a PersistentVolume](https://kubernetes.io/docs/tasks/administer-cluster/change-pv-reclaim-policy/) — the patch command

## Related notes

- CKAD: [Persistent volumes and claims](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/04-persistent-volumes-and-claims.md) — the developer's view
