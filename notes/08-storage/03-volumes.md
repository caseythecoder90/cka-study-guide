# 03 — Volumes

A container's own filesystem is lost when the container restarts ([01](01-docker-storage.md)). A **volume** is a directory that belongs to the **Pod** instead: every container in the Pod can mount it, and it survives container restarts. Whether it also survives the Pod, or the node, depends on the **volume type**.

---

## 1. Two halves: define it, then mount it

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: random-number-generator
spec:
  restartPolicy: Never               # the command finishes; the default (Always) would run it again and again
  containers:
  - name: alpine
    image: alpine:3.20
    command: ["/bin/sh", "-c"]
    args: ["shuf -i 0-100 -n 1 >> /opt/number.out"]
    volumeMounts:                    # container level: WHERE it appears
    - name: data-volume              # must match a name under volumes
      mountPath: /opt
  volumes:                           # Pod level: WHAT it is
  - name: data-volume
    hostPath:                        # exactly one type per volume
      path: /data
      type: DirectoryOrCreate
```

The container writes `/opt/number.out`; the file is really `/data/number.out` on the node.

| `volumeMounts` field | Effect |
|---|---|
| `mountPath` | Directory (or file) inside the container. **Hides** whatever the image had there |
| `readOnly: true` | This container can't write to it |
| `subPath: conf/app.conf` | Mount one file or subdirectory of the volume and leave the rest of the target directory alone. ConfigMap and Secret updates don't reach a `subPath` mount |

Each container mounts the volume for itself: two containers can use the same volume at different paths, one of them read-only.

## 2. Which type to use

| Type | Survives container restart | Survives Pod deletion | Same data from another node | Use for |
|---|:-:|:-:|:-:|---|
| `emptyDir` | yes | no | no | Scratch space, sharing files between containers of one Pod |
| `hostPath` | yes | yes, on that node | **no** | Node agents that need node files; single-node labs |
| `configMap`, `secret`, `downwardAPI`, `projected` | yes | Comes from the API, not the Pod | yes | Configuration, credentials, Pod metadata |
| `nfs` | yes | yes | yes | Shared files on an existing NFS server |
| `persistentVolumeClaim` | yes | yes | Depends on the storage behind it | **Application data** (next chapter) |
| `image` | yes | Comes from the registry | yes | Read-only files shipped as an image |

## 3. Examples for each type

Each block is the `volumes:` entry; the `volumeMounts` half is always the same as in section 1. Full Pods to run are in [`examples/volumes/`](../../examples/volumes/).

### emptyDir

Created empty when the Pod lands on a node, deleted with the Pod.

```yaml
volumes:
- name: cache
  emptyDir: {}                       # on the node's disk, no limit
```

```yaml
volumes:
- name: cache
  emptyDir:
    sizeLimit: 500Mi                 # going over it gets the Pod evicted
```

```yaml
volumes:
- name: ram
  emptyDir:
    medium: Memory                   # tmpfs: fast, never on disk
    sizeLimit: 64Mi                  # files count against the container's memory limit
```

Sharing it between two containers:

```yaml
spec:
  containers:
  - name: writer
    image: busybox:1.36
    command: ["sh", "-c", "while true; do date >> /out/out.log; sleep 5; done"]
    volumeMounts:
    - {name: shared, mountPath: /out}
  - name: reader
    image: busybox:1.36
    command: ["sleep", "3600"]
    volumeMounts:
    - {name: shared, mountPath: /in, readOnly: true}
  volumes:
  - name: shared
    emptyDir: {}
```

### hostPath

Mounts a file or directory from **the node the Pod runs on**.

```yaml
volumes:
- name: varlog
  hostPath:
    path: /var/log
    type: Directory                  # must already exist
```

| `type` | Meaning |
|---|---|
| `""` (default) | No check before mounting |
| `Directory` / `File` | Must exist, otherwise the Pod stays in `ContainerCreating` |
| `DirectoryOrCreate` / `FileOrCreate` | Created if missing, owned by root. `FileOrCreate` doesn't create the parent directory |
| `Socket`, `CharDevice`, `BlockDevice` | Must exist and be of that kind |

![hostPath /data: web-a on node 1 writes number.out to /data on node 1, while web-b on node 2 sees an empty /data because it is a different directory on node 2. With nfs, or a PVC on shared storage: web-a on node 1 writes number.out and web-b on node 2 reads it, because both mount one export on the storage server](./diagrams/04-hostpath-vs-network-volume.svg)

- **Not for application data.** Reschedule the Pod to another node and it sees a different, probably empty, directory.
- **A security risk.** A Pod that can mount node paths can read node credentials or the runtime socket. The `baseline` Pod Security level blocks it ([07-16](../07-security/16-security-contexts.md)).
- **Where you'll meet it:** the kubeadm control plane. etcd's data (`/var/lib/etcd`) and the certificates (`/etc/kubernetes/pki`) are `hostPath` volumes in `/etc/kubernetes/manifests/`.

### configMap and secret

```yaml
volumes:
- name: config
  configMap:
    name: app-config                 # field is "name"
    items:                           # optional: only some keys, with chosen file names
    - key: app.properties
      path: application.properties
- name: creds
  secret:
    secretName: app-secret           # field is "secretName"
    defaultMode: 0400
```

Each key becomes a file. Details: [05-05](../05-application-lifecycle-management/05-configmaps.md), [05-06](../05-application-lifecycle-management/06-secrets.md).

### downwardAPI and projected

```yaml
volumes:
- name: podinfo
  downwardAPI:                       # the Pod's own metadata as files
    items:
    - path: labels
      fieldRef:
        fieldPath: metadata.labels
- name: all
  projected:                         # several sources in ONE directory
    sources:
    - configMap:
        name: app-config
    - secret:
        name: app-secret             # here the field is "name"
```

The ServiceAccount token volume in every Pod is a `projected` volume ([07-13](../07-security/13-service-accounts.md)).

### nfs

```yaml
volumes:
- name: share
  nfs:
    server: nfs.example.com
    path: /exports/data              # must exist and be exported
    readOnly: false
```

Many Pods on many nodes can write at once. Every node needs the NFS client (`nfs-common` on Debian and Ubuntu).

### persistentVolumeClaim

```yaml
volumes:
- name: data
  persistentVolumeClaim:
    claimName: mysql-pvc             # a PVC in the same namespace
```

The normal choice for application data: the Pod names a claim, and doesn't need to know what storage is behind it. Cloud disks are used this way, through a CSI driver ([02](02-container-storage-interface.md)).

### local (PersistentVolume only)

A disk or directory on one named node. Unlike `hostPath`, the scheduler knows which node, through the required `nodeAffinity`, and always sends the Pod there. It can't go directly in a Pod.

```yaml
apiVersion: v1
kind: PersistentVolume
metadata:
  name: local-pv
spec:
  capacity:
    storage: 10Gi
  accessModes: ["ReadWriteOnce"]
  storageClassName: local-storage
  local:
    path: /mnt/disks/ssd1            # must already exist on the node
  nodeAffinity:
    required:
      nodeSelectorTerms:
      - matchExpressions:
        - key: kubernetes.io/hostname
          operator: In
          values: ["node01"]
```

### image

```yaml
volumes:
- name: files
  image:                             # the contents of an image, read-only. Stable since 1.36
    reference: registry.example.com/models/sentiment:1.0
    pullPolicy: IfNotPresent
```

## 4. Commands and troubleshooting

```bash
k explain pod.spec.volumes                             # every type
k explain pod.spec.volumes.hostPath                    # fields of one type
k explain pod.spec.containers.volumeMounts
k describe pod <pod>                                   # Mounts: per container, Volumes: per Pod, Events
k exec <pod> -c <container> -- df -h <mountPath>       # is it mounted, and from what?
k get pod <pod> -o jsonpath='{.spec.volumes}'
ls /var/lib/kubelet/pods/$(k get pod <pod> -o jsonpath='{.metadata.uid}')/volumes/    # on its node
```

There's no `kubectl run` flag for volumes: generate the Pod with `$do`, add both halves, apply. Volumes on an existing Pod can't normally be edited, so use `k replace --force -f pod.yaml`. For a Deployment, edit `spec.template.spec` and it rolls out.

| Symptom | Cause |
|---|---|
| `volumeMounts[0].name: Not found: "data"` when applying | The mount's name doesn't match any entry in `volumes` |
| `ContainerCreating`, event `hostPath type check failed` | `type: Directory` or `File`, and the path doesn't exist on that node |
| `ContainerCreating`, event `configmap "x" not found` | Create it in the Pod's namespace; the Pod then starts by itself |
| `ContainerCreating`, event `FailedMount` for NFS | Server or export wrong, or no NFS client on the node |
| Pod evicted: `Usage of EmptyDir volume ... exceeds the limit` | Raise `sizeLimit` or write less |
| Application files vanished after adding a volume | The mount hides the image's directory: choose another `mountPath`, or use `subPath` |
| `Permission denied` when writing | The container isn't root: set `fsGroup` ([07-16](../07-security/16-security-contexts.md)). It doesn't change `hostPath` ownership: fix that on the node |

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| `random-number-generator` has no `restartPolicy` | With the default `Always`, the container exits and is restarted over and over (`CrashLoopBackOff`), adding a line each time. Set `restartPolicy: Never` |
| `awsElasticBlockStore` in the Pod spec | The built-in driver was removed in 1.27. The field is still accepted, but needs the AWS EBS CSI driver installed. Use a PVC |
| GlusterFS, Flocker, ScaleIO and Ceph as volume types | Their built-in drivers are gone and the fields no longer work. Ceph has a CSI driver ([02](02-container-storage-interface.md#4-in-tree-drivers-that-are-gone)) |

---

## Exam angle

- **"Add a sidecar that reads the app's log":** one `emptyDir`, mounted in both containers.
- **"Mount `/var/log` from the node read-only":** `hostPath` with `type: Directory`, plus `readOnly: true` on the **mount**.
- **Writing it fast:** `$do` for the Pod, `volumes` and `volumeMounts` by hand. Use `k explain pod.spec.volumes.<type>` for field names.
- **Verify** by writing a file in one container and reading it in the other, or on the node.
- **Trap:** field names differ: `configMap.name` but `secret.secretName`, and `persistentVolumeClaim.claimName`.

## References

- [Volumes](https://kubernetes.io/docs/concepts/storage/volumes/) — how volumes work, "Using subPath", "Read-only mounts"
- [Volume types](https://kubernetes.io/docs/reference/storage/volume-types/) — YAML for each type: `emptyDir`, `hostPath` (table of `type` values), `nfs`, `local`, "Removed volume types"
- [Configure a Pod to Use a Volume for Storage](https://kubernetes.io/docs/tasks/configure-pod-container/configure-volume-storage/) — an `emptyDir` walkthrough
- [Projected Volumes](https://kubernetes.io/docs/concepts/storage/projected-volumes/) — several sources in one directory

## Related notes

- CKAD: [Kubernetes volumes](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/03-kubernetes-volumes.md) — the developer's view
