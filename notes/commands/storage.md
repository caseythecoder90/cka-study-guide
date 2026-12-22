# Storage commands

Container storage, volumes, PersistentVolumes and claims. Chapters in [`../08-storage/`](../08-storage/).

## Container layers and mounts (Docker)

Chapter: [08-01](../08-storage/01-docker-storage.md).

```bash
docker image history <image>                 # layers and sizes
docker system df -v                          # images, writable layers, volumes, build cache
docker ps -s                                 # SIZE = writable container layer
docker diff <container>                      # files added/changed/deleted in the writable layer
docker volume create data_volume
docker run --mount type=volume,src=data_volume,dst=/var/lib/mysql mysql
docker run --mount type=bind,src=/data/mysql,dst=/var/lib/mysql mysql      # fails if /data/mysql is missing
docker run -v /data/mysql:/var/lib/mysql mysql                             # -v: creates the host dir if missing
docker volume inspect data_volume            # Mountpoint: /var/lib/docker/volumes/data_volume/_data
docker info | grep -A1 'Storage Driver'
```

## On a Kubernetes node

```bash
crictl imagefsinfo                           # where containerd keeps layers, usage
crictl images
sudo du -sh /var/lib/containerd /var/lib/kubelet/pods
k describe node <node> | grep -i pressure    # DiskPressure
```

## Volume drivers (Docker)

```bash
docker volume ls                             # DRIVER column
docker volume create --driver local --opt type=nfs --opt o=addr=<ip>,rw --opt device=:/<path> nfs-vol
docker run --mount type=volume,volume-driver=<plugin>,src=<vol>,dst=<path> <image>   # --volume-driver only works with -v
```

## CSI drivers

Chapter: [08-02](../08-storage/02-container-storage-interface.md).

```bash
k get csidrivers                             # installed drivers
k get csinodes                               # how many are registered per node
k get csinode <node> -o jsonpath='{.spec.drivers[*].name}'
k get volumeattachments                      # which PV is attached to which node
k get sc                                     # PROVISIONER = driver name
k get pods -A | grep -i csi
k describe pvc <pvc>                         # why it is Pending
ls /var/lib/kubelet/plugins/ /var/lib/kubelet/plugins_registry/   # on a node
```

## Volumes in a Pod

Chapter: [08-03](../08-storage/03-volumes.md). Manifests: [`examples/volumes/`](../../examples/volumes/).

```bash
k explain pod.spec.volumes                             # all types
k explain pod.spec.volumes.hostPath                    # one type's fields
k explain pod.spec.containers.volumeMounts
k run web --image=busybox:1.36 $do -- sleep 3600 > pod.yaml   # then add volumes + volumeMounts
k replace --force -f pod.yaml                          # change volumes on an existing Pod
k describe pod <pod>                                   # Mounts, Volumes, FailedMount events
k exec <pod> -c <container> -- df -h <mountPath>
```

## PersistentVolumes

Chapter: [08-04](../08-storage/04-persistent-volumes.md). No generator: copy the YAML from the docs tutorial.

```bash
k get pv                                               # cluster-scoped: no -n
k get pv --sort-by=.spec.capacity.storage
k describe pv <pv>                                     # Source, Claim, Message
k explain pv.spec
k patch pv <pv> -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'            # before deleting the claim
k patch pv <pv> --type=json -p '[{"op":"remove","path":"/spec/claimRef"}]'          # Released -> Available
```

## PersistentVolumeClaims

Chapter: [08-05](../08-storage/05-persistent-volume-claims.md). No generator: copy the YAML from the docs tutorial.

```bash
k get pv,pvc -A                                        # Bound? which PV?
k describe pvc <pvc>                                   # Events (why Pending), Used By (which Pods)
k get sc                                               # default class, does the named class exist
k explain pvc.spec
k patch pvc <pvc> -p '{"spec":{"resources":{"requests":{"storage":"2Gi"}}}}'   # grow only
k replace --force -f pvc.yaml                          # fix a wrong claim (spec is immutable)
```

## StorageClasses

Chapter: [08-06](../08-storage/06-storage-classes.md). No generator: copy the YAML from the docs.

```bash
k get sc                                               # (default), PROVISIONER, VOLUMEBINDINGMODE
k annotate sc <sc> storageclass.kubernetes.io/is-default-class=true --overwrite    # make default
k annotate sc <old> storageclass.kubernetes.io/is-default-class=false --overwrite  # unset the old one
k patch sc <sc> -p '{"allowVolumeExpansion":true}'
k get csidrivers                                       # is the provisioner installed?
k explain sc
```
