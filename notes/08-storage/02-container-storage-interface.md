# 02 — Container Storage Interface (CSI)

**CSI** is the standard API between a container orchestrator (Kubernetes) and a storage system. A vendor writes one **CSI driver**, you install it as ordinary Pods, and the cluster can create, attach and mount that vendor's volumes. No Kubernetes code changes.

---

## 1. Three interfaces, one reason

Kubernetes doesn't run containers, wire networks or create disks itself. It calls plugins through three interfaces:

| Interface | Plugs in | Called by | Examples | Look on a node |
|---|---|---|---|---|
| **CRI** (runtime) | Container runtimes | kubelet, over gRPC | containerd, CRI-O | `/run/containerd/containerd.sock` |
| **CNI** (network) | Pod networking | The container runtime, by running a binary | Calico, Cilium, Flannel | `/etc/cni/net.d/`, `/opt/cni/bin/` |
| **CSI** (storage) | Storage systems | Sidecar containers and the kubelet, over gRPC | AWS EBS, Azure Disk, Ceph, NFS | `/var/lib/kubelet/plugins/` |

CRI and CSI exist for the same reason: vendor code used to be compiled into Kubernetes.

| | Runtimes → CRI | Storage → CSI |
|---|---|---|
| At first | The kubelet had **Docker Engine** support built in; it was the only runtime | Every volume plugin was **in-tree**: compiled into the Kubernetes binaries |
| The problem | rkt was added in 1.3 by building it into the kubelet too. Each runtime meant more kubelet code to maintain | A vendor's fix had to wait for a Kubernetes release, and its bugs ran inside core components |
| The interface | **CRI** in 1.5 (December 2016): the kubelet is a gRPC client of any runtime | **CSI**: alpha in 1.9, beta in 1.10, **GA in 1.13** |
| Old code removed | Docker Engine doesn't speak CRI, so an adapter (dockershim) stayed in the kubelet until **1.24** | In-tree drivers removed one by one (section 4) |

containerd was never the built-in runtime. It arrived later, as one of the runtimes that speak CRI. Full story: [02-02](../02-core-concepts/02-docker-vs-containerd.md).

## 2. The calls (RPCs)

CSI defines a set of gRPC calls. The orchestrator side makes the call; the driver does the work on the storage system.

| Call | When | What the driver does |
|---|---|---|
| `CreateVolume` | A PVC needs a new volume | Creates the disk or share |
| `ControllerPublishVolume` | A Pod using the volume was scheduled to a node | **Attaches** the volume to that node |
| `NodeStageVolume` | First use on that node | Formats it if needed and mounts it at a staging path |
| `NodePublishVolume` | For each Pod | Mounts it into the Pod's volume directory |
| `NodeUnpublishVolume`, `NodeUnstageVolume`, `ControllerUnpublishVolume` | The Pod is gone | The same steps in reverse |
| `DeleteVolume` | The volume is released and its reclaim policy is `Delete` | Deletes the disk |

Drivers skip steps they don't need: NFS has nothing to attach.

## 3. How a driver runs in the cluster

![kube-apiserver holds PVC, PV and VolumeAttachment objects. In the CSI controller Pod (a Deployment with one active replica), the external-provisioner and external-attacher sidecars watch the API server and call CreateVolume, ControllerPublishVolume and DeleteVolume on the driver's Controller service, which uses the vendor API to reach the storage system such as EBS, Azure Disk or Ceph. On every node, the kubelet sees a Pod scheduled there and calls NodeStageVolume and NodePublishVolume on the driver's Node service, a DaemonSet Pod, which formats and mounts the volume into the Pod](./diagrams/03-csi-call-flow.svg)

| Part | Runs as | Job |
|---|---|---|
| **Controller plugin** | Deployment (or StatefulSet) | Create, delete, attach, detach. The driver plus Kubernetes **sidecars** (`external-provisioner`, `external-attacher`, `external-resizer`, `external-snapshotter`) |
| **Node plugin** | **DaemonSet** | Mount and unmount on its own node. The driver plus `node-driver-registrar`, which registers it with the kubelet |

The control plane never calls a driver directly. The sidecars watch the API server and make the calls; on the node, the kubelet calls the driver through a Unix socket.

Objects to know, all in `storage.k8s.io` and cluster-scoped:

| Object | Tells you |
|---|---|
| `CSIDriver` | Which drivers are installed |
| `CSINode` | Which drivers are registered on each node |
| `VolumeAttachment` | Which PV is attached to which node |
| `StorageClass` | `provisioner:` is the driver's name, e.g. `ebs.csi.aws.com` |

A PersistentVolume backed by CSI has `spec.csi.driver` (the driver's name) and `spec.csi.volumeHandle` (the volume's ID in the storage system).

**A plain kubeadm cluster has no CSI driver and no StorageClass.** You install one from the vendor's manifest or Helm chart.

## 4. In-tree drivers that are gone

| Volume type in old YAML | Driver removed in | Today |
|---|---|---|
| `awsElasticBlockStore`, `azureDisk` | 1.27 | Redirected to the CSI driver |
| `gcePersistentDisk` | 1.28 | Redirected |
| `azureFile`, `vsphereVolume` | 1.30 | Redirected |
| `cinder` | 1.26 | Redirected |
| `portworxVolume` | 1.36 | Redirected |
| `glusterfs` | 1.26 | **No longer works** |
| `cephfs`, `rbd` | 1.31 | **No longer works**: use the Ceph CSI driver |

"Redirected" means the old field is still accepted but handled by the CSI driver, which **must be installed**. Still built in: `emptyDir`, `hostPath`, `local`, `nfs`, `iscsi`, `fc`, and the `configMap`, `secret`, `projected` and `downwardAPI` types.

## 5. Commands and troubleshooting

```bash
k get csidrivers                          # installed drivers
k get csinodes                            # DRIVERS = how many are registered on each node
k get csinode <node> -o jsonpath='{.spec.drivers[*].name}'
k get volumeattachments                   # ATTACHER, PV, NODE, ATTACHED
k get sc                                  # PROVISIONER = driver name
k get pods -A | grep -i csi               # controller and node Pods
ls /var/lib/kubelet/plugins/ /var/lib/kubelet/plugins_registry/    # on a node: driver sockets
```

Find which step failed, then read that component's logs:

| Symptom | Failing step | Look at |
|---|---|---|
| PVC stays `Pending` | `CreateVolume` | `k describe pvc`; is the StorageClass's provisioner in `k get csidrivers`? Then the controller Pod's `csi-provisioner` logs |
| Pod stuck in `ContainerCreating`, event `FailedAttachVolume` | `ControllerPublishVolume` | `k get volumeattachments`; still attached to another node? |
| Pod stuck in `ContainerCreating`, event `FailedMount` | `NodeStageVolume` / `NodePublishVolume` | The driver's DaemonSet Pod **on that node**, then `journalctl -u kubelet` |
| `driver name ... not found in the list of registered CSI drivers` | Registration | Node Pod missing on that node (taint without a toleration?) |

A PVC can also be `Pending` on purpose: with `volumeBindingMode: WaitForFirstConsumer` it waits for a Pod to use it.

## 6. Corrections to the slides

| Slide | Correct |
|---|---|
| rkt listed as a CRI runtime | rkt is discontinued. Current choices are containerd and CRI-O |
| GlusterFS listed as a CSI example | Its in-tree driver was removed in 1.26 and has no redirect |
| "Call to place a workload that uses the volume onto a node" (`ControllerPublishVolume`) | The call doesn't place the workload: the **scheduler** already did. It makes the volume available on the chosen node |

---

## Exam angle

- **Curriculum item "Understand extension interfaces (CNI, CSI, CRI)":** know which component each one plugs in and where it lives on a node.
- **"Which CSI drivers are installed / on which nodes?":** `k get csidrivers`, `k get csinodes`.
- **A PVC that never binds:** check that the StorageClass's provisioner exists as a driver before anything else.
- **You won't write a driver.** Storage tasks are about PVs, PVCs and StorageClasses, which sit on top of this.
- **Trap:** restarting the controller Pod for a mount error. Mounts fail in the **DaemonSet** Pod on the node where the workload runs.

## References

- [Volumes](https://kubernetes.io/docs/concepts/storage/volumes/) — "Out-of-tree volume plugins", "csi" (the PV fields)
- [Volume types](https://kubernetes.io/docs/reference/storage/volume-types/) — "Removed volume types", and YAML for each built-in type
- [Kubernetes CSI documentation](https://kubernetes-csi.github.io/docs/) — "Deploying a CSI Driver on Kubernetes", sidecar containers
- [Introducing Container Runtime Interface (CRI) in Kubernetes](https://kubernetes.io/blog/2016/12/container-runtime-interface-cri-in-kubernetes/) — why CRI was created

## Related notes

- CKAD: [Volume driver plugins](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/02-volume-driver-plugins.md) — the developer's view
