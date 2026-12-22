# 05 — PersistentVolumeClaims (PVC)

A **PersistentVolumeClaim** is a request for storage: this much, with this access. Kubernetes finds a PersistentVolume ([04](04-persistent-volumes.md)) that satisfies it, or has one created, and **binds** the two. Pods then use the claim by name.

---

## 1. Creating a claim

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: myclaim
  namespace: dev                     # a claim is namespaced, a PV is not
spec:
  accessModes:
  - ReadWriteOnce
  storageClassName: manual
  resources:
    requests:
      storage: 500Mi
```

```bash
k apply -f pvc.yaml
k get pvc -n dev
# NAME      STATUS   VOLUME   CAPACITY   ACCESS MODES   STORAGECLASS
# myclaim   Bound    pv-web   1Gi        RWO            manual
```

CAPACITY is the size of the PV it got, not the size it asked for.

There's no `kubectl create pvc`: copy the YAML from the docs tutorial in References. After creation the spec can't be edited, except to **increase** the size (section 5).

## 2. How a claim is matched

A PV must pass **every** check:

| Check | Rule |
|---|---|
| Status | The PV is `Available` (not `Bound` or `Released`) |
| Capacity | PV size **≥** requested size |
| Access modes | The PV offers every mode the claim asks for |
| Storage class | `storageClassName` is identical on both |
| Volume mode | Same (`Filesystem` unless set) |
| Selector | If the claim has one, the PV's labels match it |

If several pass, Kubernetes takes the **smallest**. The claim gets that whole PV; the leftover space can't be used by another claim.

![PVC myclaim asks for 500Mi, ReadWriteOnce, class manual. pv-e (1Gi, RWO, manual) is the smallest match and is bound, all 1Gi. pv-d (10Gi, RWO, manual) also matches but is larger. pv-c (1Gi, ROX, manual) doesn't offer ReadWriteOnce, pv-b (1Gi, RWO, class fast) has a different class, and pv-a (100Mi, RWO, manual) is too small](./diagrams/07-pvc-binding.svg)

With no match, the claim waits in `Pending` and binds by itself when a suitable PV appears.

### storageClassName: three different meanings

| In the claim | Effect |
|---|---|
| `storageClassName: manual` | Only PVs with class `manual`, or a new PV from a StorageClass with that name |
| `storageClassName: ""` | Only PVs with **no** class; never creates one |
| Field left out | The cluster's **default** StorageClass is filled in, if there is one. Otherwise as `""` |

The last row is the usual surprise: your PV has no class, the claim leaves the field out, the cluster has a default class, and they never match. Set the field on both.

### Choosing a specific PV

```yaml
spec:
  volumeName: pv-web                 # by name: the most direct
```

```yaml
spec:
  selector:                          # by the PV's labels
    matchLabels:
      type: hostpath
```

Both still need the class, access mode and size to fit. A claim with a `selector` never gets a dynamically created volume.

## 3. Using it in a Pod or Deployment

```yaml
spec:
  containers:
  - name: nginx
    image: nginx:1.27
    volumeMounts:
    - name: html
      mountPath: /usr/share/nginx/html
  volumes:
  - name: html
    persistentVolumeClaim:
      claimName: myclaim             # same namespace as the Pod
```

In a Deployment this goes under `spec.template.spec`. **All replicas share the one claim**, so more than one replica across nodes needs `ReadWriteMany` storage. For one volume per Pod, use a StatefulSet with `volumeClaimTemplates`.

A complete PV, claim and Deployment to run: [`examples/volumes/pv-pvc-deployment.yaml`](../../examples/volumes/pv-pvc-deployment.yaml).

## 4. Deleting a claim

What happens next depends on the PV's `persistentVolumeReclaimPolicy` ([04](04-persistent-volumes.md#3-lifecycle-and-reclaim-policy)):

| Policy | PV | Data |
|---|---|---|
| `Retain` | `Released`: needs an administrator before it can be reused | Kept |
| `Delete` | Deleted | Deleted, along with the real disk |
| `Recycle` | `Available` again after `rm -rf` | Wiped at file level. **Deprecated**; only `nfs` and `hostPath` support it |

**A claim in use isn't removed.** `k delete pvc` hangs and the claim shows `Terminating` until every Pod using it is gone (finalizer `kubernetes.io/pvc-protection`). Delete the Pods, or scale the Deployment to 0; don't remove the finalizer.

```bash
k describe pvc myclaim | grep "Used By"        # which Pods hold it
```

## 5. Making a claim bigger

```bash
k get sc <class> -o jsonpath='{.allowVolumeExpansion}'                 # must be true
k patch pvc myclaim -p '{"spec":{"resources":{"requests":{"storage":"2Gi"}}}}'
k get pvc myclaim -w                                                   # CAPACITY changes when it's done
```

Only for CSI volumes whose StorageClass allows it. Edit the **claim**, never the PV. Claims can't shrink.

## 6. Troubleshooting a Pending claim

```bash
k describe pvc myclaim               # Events say why
k get pv                             # compare CAPACITY, ACCESS MODES, STORAGECLASS, STATUS
k get sc                             # is there a default? does the named class exist?
```

| Event or symptom | Cause and fix |
|---|---|
| `no persistent volumes available for this claim and no storage class is set` | No PV matches. Go through the table in section 2 |
| `storageclass.storage.k8s.io "x" not found` | No PV of class `x` matches, and no StorageClass `x` exists to create one |
| `waiting for first consumer to be created before binding` | **Normal** with `WaitForFirstConsumer`: create the Pod |
| Waiting for a volume to be created by an external provisioner | The CSI driver isn't creating it: check its controller Pod ([02](02-container-storage-interface.md#5-commands-and-troubleshooting)) |
| Matching PV is `Released` | Remove its `claimRef` ([04](04-persistent-volumes.md#3-lifecycle-and-reclaim-policy)) |
| Pod `Pending`: `persistentvolumeclaim "x" not found` | Wrong `claimName`, or the claim is in another namespace |
| Pod `Pending`: `pod has unbound immediate PersistentVolumeClaims` | The claim is the problem, not the Pod |

To fix a wrong claim, delete and recreate it: `k replace --force -f pvc.yaml`.

## 7. Corrections to the slides

| Slide or lecture | Correct |
|---|---|
| PVs and PVCs are "two separate objects in the Kubernetes namespace" | Only the claim is namespaced. PVs are cluster-scoped |
| Reclaim policy `Delete`: "Deletes PV" | It deletes the PV **and the storage behind it**, including the data |
| nginx Pod mounts the claim at `/var/www/html` | It mounts, but nginx serves `/usr/share/nginx/html`, so the files never appear on the site |
| Claim without `storageClassName` | Works only if the cluster has no default StorageClass. Set it to match the PV |

---

## Exam angle

- **Typical task:** create a PV, create a PVC that binds to it, mount it in a Pod or Deployment. Do it in that order and check `k get pv,pvc` shows `Bound` before the Pod.
- **"Fix the Pending claim":** `k describe pvc`, then compare class, access mode and size against `k get pv`. One of the three is wrong.
- **"A new claim must reuse the existing Released volume":** remove `claimRef` from the PV, then create the claim with the same class and `volumeName`.
- **Access mode mismatch is the favourite trap:** `ReadWriteMany` in the claim and `ReadWriteOnce` in the PV look alike at speed.
- **Namespace:** the claim and the Pod must share it.

## References

- [Persistent Volumes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/) — "Binding", "PersistentVolumeClaims", "Claims As Volumes", "Expanding Persistent Volumes Claims"
- [Configure a Pod to Use a PersistentVolume for Storage](https://kubernetes.io/docs/tutorials/configuration/configure-persistent-volume-storage/) — copy-ready PV, PVC and Pod YAML

## Related notes

- CKAD: [Persistent volumes and claims](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/04-persistent-volumes-and-claims.md) — the developer's view
- CKAD: [PV and PVC speed run](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/08-pv-pvc-speed-run.md) — timed drill
