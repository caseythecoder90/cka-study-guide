# 06 — StorageClasses

Creating a disk and writing a PersistentVolume for every claim ([04](04-persistent-volumes.md)) is **static provisioning**. A **StorageClass** automates it: it names a **provisioner** (usually a CSI driver, [02](02-container-storage-interface.md)) and its settings, and every claim that asks for the class gets a new disk and PV made for it. That's **dynamic provisioning**.

![Static: the administrator creates the disk in the cloud console or on an NFS server, writes a PV pointing at it, the developer creates a PVC, and it's bound to an existing PV, or stays Pending if none matches. Dynamic: the administrator writes one StorageClass with a provisioner and parameters, the developer creates a PVC with storageClassName fast, the provisioner creates the disk and the PV, and the claim is bound to its own new PV](./diagrams/08-static-vs-dynamic.svg)

You still write the PVC and the Pod. Only the disk and the PV are automatic.

---

## 1. The YAML

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: fast                         # cluster-scoped: no namespace
provisioner: ebs.csi.aws.com         # must match an installed driver
parameters:                          # passed to the driver as is; every driver has its own
  type: gp3
  encrypted: "true"                  # values are always strings
reclaimPolicy: Delete
volumeBindingMode: WaitForFirstConsumer
allowVolumeExpansion: true
```

These are **top-level fields**: a StorageClass has no `spec`.

| Field | Values | If omitted |
|---|---|---|
| `provisioner` | The CSI driver's name, or `kubernetes.io/no-provisioner` | Required |
| `parameters` | Depends on the driver: disk type, encryption, filesystem | The driver's defaults |
| `reclaimPolicy` | `Delete`, `Retain`: copied into each PV it creates | **`Delete`**: deleting the claim destroys the data |
| `volumeBindingMode` | `Immediate`, `WaitForFirstConsumer` | `Immediate` |
| `allowVolumeExpansion` | `true` lets claims grow ([05](05-persistent-volume-claims.md#5-making-a-claim-bigger)) | Not allowed |
| `mountOptions` | List, for drivers that support it | None |

`provisioner`, `parameters`, `reclaimPolicy` and `volumeBindingMode` **can't be changed later**: delete and recreate the class. Existing PVs and claims aren't affected. `allowVolumeExpansion` can be edited.

**The claim** only names the class:

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: myclaim
spec:
  accessModes: ["ReadWriteOnce"]
  storageClassName: fast
  resources:
    requests:
      storage: 5Gi
```

The new PV is called `pvc-<claim's UID>`. If an `Available` PV with the same class already fits, the claim takes that instead of creating one.

## 2. volumeBindingMode

| | `Immediate` | `WaitForFirstConsumer` |
|---|---|---|
| Volume is created or bound | As soon as the claim exists | When a Pod using the claim is scheduled |
| Claim before there's a Pod | `Bound` | **`Pending`, and that's correct** |
| Good for | Storage every node can reach (NFS) | Cloud disks in one zone, `local` disks |
| Risk | The disk lands in zone A, the Pod can only run in zone B: unschedulable | — |

Don't set `nodeName` in a Pod whose claim is waiting: that bypasses the scheduler, so the claim stays `Pending`. Use a `nodeSelector`.

## 3. The default class

A claim without `storageClassName` gets the class marked as default:

```bash
k get sc                             # shows "fast (default)"
k annotate sc fast storageclass.kubernetes.io/is-default-class=true --overwrite
k annotate sc old-class storageclass.kubernetes.io/is-default-class=false --overwrite   # unset the old one
```

In YAML it's an annotation, and the value is a string: `storageclass.kubernetes.io/is-default-class: "true"`. With two defaults, the newest wins. To opt out in a claim, use `storageClassName: ""`.

## 4. Several classes, and classes that create nothing

Offer different kinds of storage as different classes. Developers pick by name and don't need to know the provider:

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: silver
provisioner: pd.csi.storage.gke.io
parameters:
  type: pd-standard                  # hard disk
---
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: gold
provisioner: pd.csi.storage.gke.io
parameters:
  type: pd-ssd                       # SSD
---
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: platinum
provisioner: pd.csi.storage.gke.io
parameters:
  type: pd-ssd
  replication-type: regional-pd      # SSD, copied to a second zone
```

**`kubernetes.io/no-provisioner`** creates nothing: you still write the PVs. It exists to give `local` volumes `WaitForFirstConsumer`, so the scheduler picks a node before the claim binds:

```yaml
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: local-storage
provisioner: kubernetes.io/no-provisioner
volumeBindingMode: WaitForFirstConsumer
```

A bare kubeadm cluster has **no StorageClass at all**. For practice, install the [local-path provisioner](https://github.com/rancher/local-path-provisioner) and run [`examples/volumes/storage-class.yaml`](../../examples/volumes/storage-class.yaml).

## 5. Commands and troubleshooting

```bash
k get sc                             # PROVISIONER, RECLAIMPOLICY, VOLUMEBINDINGMODE, ALLOWVOLUMEEXPANSION
k describe sc fast
k explain sc
k get csidrivers                     # is the provisioner installed?
k get pvc,pv
```

| Symptom | Cause and fix |
|---|---|
| Claim `Pending`, `waiting for first consumer` | Normal: create the Pod |
| Claim `Pending`, `storageclass.storage.k8s.io "x" not found` | Typo in `storageClassName`, or the class doesn't exist |
| Claim `Pending`, waiting for an external provisioner | Driver not installed or its controller Pod is failing: `k get csidrivers`, then its logs |
| `ProvisioningFailed` | Wrong `parameters`, unsupported access mode, or missing cloud permissions: the event has the provider's message |
| Claim `Pending` with a `no-provisioner` class | No PV of that class is `Available`: write one |
| Data gone after deleting a claim | `reclaimPolicy: Delete`. Use a class with `Retain`, or patch the PV beforehand |

## 6. Corrections to the slides

| Slide or lecture | Correct |
|---|---|
| `provisioner: kubernetes.io/gce-pd` | The built-in driver was removed in 1.28. The old name is redirected to the CSI driver, which must be installed. Write `pd.csi.storage.gke.io` |
| Volume plugin list as provisioners | Mostly built-in drivers that no longer exist ([02](02-container-storage-interface.md#4-in-tree-drivers-that-are-gone)). NFS and `local` never had a built-in provisioner |
| "We no longer need the **PVC** definition" | The **PV** definition. You still write the claim |
| PV and storage are created "when the storage class is created" | When a **claim** uses the class, or when the claim's first Pod is scheduled |
| `gcloud ... --size 1GB` with a 500Mi PV | The PV's `capacity` should state the disk's real size |
| Pod slide: `name: data-volume` at the same indentation as `volumeMounts` | It belongs inside the list item, under `- mountPath: /opt` |

---

## Exam angle

- **"Create a StorageClass `x` with provisioner `y`, binding mode `WaitForFirstConsumer`, and make it the default":** copy the YAML from the docs, then `k annotate`. Also set the old default to `false`.
- **Check** with `k get sc`: name, provisioner, binding mode and `(default)` are all in one line.
- **A claim that's `Pending` may be right.** With `WaitForFirstConsumer`, create the Pod before you start debugging.
- **Trap:** putting fields under `spec`. A StorageClass doesn't have one.
- **Case matters:** `WaitForFirstConsumer`, `Retain`, `allowVolumeExpansion`.

## References

- [Storage Classes](https://kubernetes.io/docs/concepts/storage/storage-classes/) — a full example at the top, "Volume binding mode", "Parameters" per provider, "Local"
- [Dynamic Volume Provisioning](https://kubernetes.io/docs/concepts/storage/dynamic-provisioning/) — a class and a claim using it
- [Change the default StorageClass](https://kubernetes.io/docs/tasks/administer-cluster/change-default-storage-class/) — the annotation commands

## Related notes

- CKAD: [Storage classes](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/05-storage-classes.md) — the developer's view
