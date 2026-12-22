# 01 — Container Storage (Docker)

Kubernetes storage (volumes, PersistentVolumes, CSI) exists to fix one property of containers: **a container's own filesystem is thrown away with the container.** This chapter shows why, using Docker because the course does; section 6 maps it onto a Kubernetes node, where containerd does the same job.

Two separate mechanisms:
- **Storage driver**: builds the container's filesystem out of image layers plus a writable layer.
- **Mounts** (volumes, bind mounts, tmpfs): put directories that live outside that filesystem into the container.

---

## 1. Image layers and the container layer

Each Dockerfile instruction that changes files creates a **layer**: a read-only set of file changes, identified by a content hash. Layers are stored once and **shared**: two images built `FROM ubuntu` with the same `RUN` steps reuse those layers, so the second build is near-instant (build cache) and uses almost no extra disk. Put rarely-changing steps (package installs) before often-changing ones (`COPY` of source code) so the cache survives code edits.

When a container starts, the runtime stacks a thin **writable container layer** on top of the image's read-only layers.

![Two containers each have their own read-write container layer, deleted with docker rm. Under both sit the same read-only image layers, stored once: layer 1 FROM ubuntu, layer 2 RUN apt-get install, layer 3 RUN pip install, layer 4 COPY source code, layer 5 ENTRYPOINT (metadata only, 0 B). Copy-on-write: editing app.py in a container copies it up into that container's writable layer; the image's copy never changes](./diagrams/01-image-and-container-layers.svg)

- **Copy-on-write:** reading a file comes from whichever layer has it. Changing a file from the image first **copies it up** into the writable layer and changes that copy. The image never changes; rebuild the image to change it for good.
- **Lifetime:** the writable layer survives `docker stop` and `docker start`. It's deleted when the container is **removed** (`docker rm`, or a container started with `--rm`). Recreating a container from the image gives a clean filesystem.
- **Not for data:** writes there are slow (copy-up), tied to one container, and hard to back up. Databases and anything you want to keep go on a mount.

```bash
docker image history myapp:1.0        # layers and their sizes
docker system df -v                   # disk use: images, containers' writable layers, volumes, build cache
docker ps -s                          # SIZE column = the writable layer
docker diff <container>               # A/C/D: files added, changed, deleted in the writable layer
```

## 2. Volumes vs bind mounts (vs tmpfs)

![The container's /var/lib/mysql is backed by a volume, managed by Docker at /var/lib/docker/volumes/name/_data and handled with docker volume create, ls and rm. Its /app/config is backed by a bind mount: any host path you choose, such as /data/mysql or /home/me/app, which Docker doesn't manage. Its /tmp/cache is backed by tmpfs: host memory only, gone when the container stops](./diagrams/02-docker-mount-types.svg)

| | **Volume** | **Bind mount** | **tmpfs** |
|---|---|---|---|
| Where the data lives | Docker's own directory: `/var/lib/docker/volumes/<name>/_data` | **Any host path you name** | Host RAM |
| Who manages it | Docker: `docker volume create/ls/inspect/rm/prune` | You (it's just a directory) | Nobody: gone at stop |
| You refer to it by | **Name** (`data_volume`) | **Absolute path** (`/data/mysql`) | — |
| If it doesn't exist | Created automatically, empty | `-v` creates an empty dir (owned by root); `--mount` fails with `bind source path does not exist` | — |
| Pre-populated from the image | Yes: an empty volume gets the image's files at that path | No: the host directory **hides** what the image had there | No |
| Survives `docker rm` | Yes, until `docker volume rm` | Yes (it's the host's files) | No |
| Remote / cloud storage | Yes, through volume drivers (section 4) | No: only this host | No |
| Typical use | Database data, anything the app owns | Config files, source code in development, host files like `/var/run/docker.sock` | Secrets or scratch data that must never touch disk |

```bash
# volume
docker volume create data_volume
docker run -v data_volume:/var/lib/mysql mysql                             # short form: name:path
docker run --mount type=volume,src=data_volume,dst=/var/lib/mysql mysql    # long form (preferred)
docker volume inspect data_volume                                          # "Mountpoint": /var/lib/docker/volumes/data_volume/_data

# bind mount
docker run -v /data/mysql:/var/lib/mysql mysql                             # first part starts with /: a bind mount
docker run --mount type=bind,src=/data/mysql,dst=/var/lib/mysql mysql
docker run --mount type=bind,src=/etc/app.conf,dst=/app/app.conf,readonly app

# tmpfs
docker run --mount type=tmpfs,dst=/tmp/cache app
```

**How `-v` decides:** if the part before `:` is a path (starts with `/`), it's a bind mount; otherwise it's a volume name. `--mount` says `type=` explicitly and doesn't create missing paths, which is why Docker recommends it.

## 3. Storage drivers

The storage driver (or, on newer installs, containerd **snapshotter**) implements the layer stacking and copy-on-write from section 1. It has nothing to do with volumes: volume data bypasses it.

| Backend | Status |
|---|---|
| **containerd image store** (snapshotters, overlayfs by default) | **Default for new Docker Engine 29.0+ installs.** Upgraded installs keep their old driver |
| **overlay2** | The classic default on every current Linux distribution; still the most common |
| fuse-overlayfs | Only for rootless Docker on kernels older than 5.11 |
| btrfs, zfs | Need a host filesystem of that type; snapshots, more setup |
| vfs | No copy-on-write; testing only |
| ~~aufs~~, ~~overlay~~ (legacy) | **Removed** in Docker Engine 24.0 |
| ~~devicemapper~~ | **Removed** in Docker Engine 25.0 |

```bash
docker info | grep -A1 'Storage Driver'    # e.g. Storage Driver: overlay2 / Backing Filesystem: extfs
```

## 4. Volume drivers

A **volume driver** creates and mounts volumes. It's a different thing from the storage driver:

| | Storage driver | Volume driver |
|---|---|---|
| Manages | The container's own filesystem: image layers + writable layer | Volumes, which live outside it |
| Data lives as long as | The container | The volume |
| Chosen | Once per host, in the daemon's configuration | Per volume |
| Examples | overlay2, containerd snapshotters | `local`, NFS through `local`, vendor plugins |

The default driver is **`local`**: a directory under `/var/lib/docker/volumes/`. It can also mount NFS. Other drivers are plugins that put the volume on a storage system or in the cloud, so the data outlives the host.

```bash
docker volume create --driver local \
  --opt type=nfs --opt o=addr=10.0.0.10,rw --opt device=:/exports/mysql nfs-vol
docker run --mount type=volume,src=nfs-vol,dst=/var/lib/mysql mysql

docker run --mount type=volume,volume-driver=<plugin>,src=ebs-vol,dst=/var/lib/mysql mysql   # driver set in --mount
docker volume ls                          # DRIVER column
docker info | grep -A1 'Plugins'          # installed volume drivers
```

Kubernetes doesn't use Docker volume drivers. Its equivalent is a **CSI driver** ([02](02-container-storage-interface.md)).

## 5. Where it all lives on the host

| Path | What |
|---|---|
| `/var/lib/docker/overlay2/` | Image and container layers (classic overlay2 store) |
| `/var/lib/docker/containers/<id>/` | Per-container config and JSON log files |
| `/var/lib/docker/volumes/<name>/_data` | Named volumes |
| `/var/lib/docker/image/` | Image metadata |
| `/var/lib/containerd/` | Layers when Docker uses the containerd image store, **and on Kubernetes nodes** |

## 6. The same ideas on a Kubernetes node

Kubernetes nodes run containerd, not Docker ([02-02](../02-core-concepts/02-docker-vs-containerd.md)). The layering is identical; the lifetimes matter more, because the kubelet replaces containers on its own:

| Docker | Kubernetes |
|---|---|
| Writable container layer | Same, per container, under `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/`. **Lost every time the container restarts** (crash, liveness probe failure, OOM kill), even though the Pod stays |
| tmpfs / scratch | `emptyDir` (lives as long as the **Pod**; `medium: Memory` for RAM) |
| Bind mount | `hostPath` (a node directory; ties the Pod to that node's data) |
| Volume with a driver | PersistentVolume + PersistentVolumeClaim through a CSI driver ([02](02-container-storage-interface.md)) |
| `/var/lib/docker/volumes/` | `/var/lib/kubelet/pods/<pod-uid>/volumes/` |

```bash
crictl imagefsinfo          # on a node: where containerd keeps image layers, and usage
crictl images               # images and sizes
sudo du -sh /var/lib/containerd /var/lib/kubelet/pods    # what fills the node's disk
```

A node short on disk (image layers, logs, emptyDirs) gets the `DiskPressure` condition and the kubelet starts evicting Pods and deleting unused images: one reason to keep data off container layers.

## 7. Corrections to the slides

| Slide or lecture | Correct |
|---|---|
| Container-layer data is "lost when the container stops" | Kept across stop/start; deleted when the container is **removed**. (On Kubernetes, a restart creates a new container, so it is lost then) |
| `/var/lib/docker/aufs` and AUFS as the example driver | AUFS was removed in Docker Engine 24.0. Current: `overlay2`, or the containerd image store (default on new 29.0+ installs) |
| Storage drivers list: AUFS, Device Mapper, Overlay | All three removed (24.0 / 25.0). Supported: overlay2, fuse-overlayfs, btrfs, zfs, vfs, containerd snapshotters |
| `docker build Dockerfile -t mmumshad/my-custom-app` | The argument is the build context, not the file: `docker build -t mmumshad/my-custom-app .` (add `-f Dockerfile2` for another file name) |
| `docker run --volume-driver rexray/ebs --mount src=ebs-vol,...` | `--volume-driver` only applies to `-v`. With `--mount`, put it inside: `--mount type=volume,volume-driver=rexray/ebs,src=ebs-vol,dst=...`. Otherwise a new volume is created with `local` |
| REX-Ray, Convoy, Flocker as volume drivers | Old projects: REX-Ray's README still describes CSI 1.0 (2018) as upcoming, and Kubernetes removed its `flocker` volume type in 1.25. On Kubernetes, use the vendor's CSI driver |
| Only `-v` shown for mounts | `--mount type=volume\|bind\|tmpfs,...` is the recommended form: explicit and doesn't silently create missing host paths |

---

## Exam angle

- **No Docker on the exam nodes.** This chapter is the "why" for Kubernetes volumes: container filesystem = ephemeral; the next chapters' `emptyDir`, `hostPath` and PVCs are the fixes.
- **"Data disappears after the container restarts":** it was written to the container layer. Mount a volume at that path.
- **Node disk tasks:** `crictl imagefsinfo`, `du -sh /var/lib/containerd /var/lib/kubelet/pods`, `k describe node` (DiskPressure).
- **hostPath vs bind mount:** same idea and same risk; the data stays on one node.

## References

- [Docker: Storage overview](https://docs.docker.com/engine/storage/) — volumes, bind mounts, tmpfs and when to use each
- [Docker: Select a storage driver](https://docs.docker.com/engine/storage/drivers/select-storage-driver/) — current drivers and the containerd image store
- [Kubernetes: Volumes](https://kubernetes.io/docs/concepts/storage/volumes/) — "Why volumes are important" (on-disk container files are ephemeral), `emptyDir` and `hostPath` under "Types of volumes"

## Related notes

- CKAD: [Docker storage](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/01-docker-storage.md) — the developer's view
