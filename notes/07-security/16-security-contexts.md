# 16 — Security Contexts

A **securityContext** sets, in the Pod spec, the same things `docker run` flags set ([15](15-docker-security.md#4-from-docker-flags-to-kubernetes)): which user the container runs as, which Linux capabilities it has, whether it may write to its own filesystem. It can be set at **Pod level** (applies to every container) and at **container level** (overrides the Pod for that container).

![Pod-level spec.securityContext with runAsUser 1000 and fsGroup 2000 applies to every container. Container app has no securityContext and runs as UID 1000, inherited from the Pod. Container sidecar sets its own securityContext with runAsUser 3000 and capabilities.add NET_ADMIN; it runs as UID 3000 because the container value wins over the Pod's, and capabilities can only be set at container level](./diagrams/15-security-context-levels.svg)

---

## 1. Which field goes where

| Field | Pod `spec.securityContext` | Container `securityContext` | What it does |
|---|:-:|:-:|---|
| `runAsUser` | yes | yes | UID of the process. Container wins |
| `runAsGroup` | yes | yes | Primary GID |
| `runAsNonRoot: true` | yes | yes | Refuse to start if the process would run as UID 0 |
| `seccompProfile`, `seLinuxOptions`, `appArmorProfile` | yes | yes | Kernel filters (CKS depth) |
| `fsGroup` | yes | — | GID that owns mounted volumes; files created there get it |
| `supplementalGroups` | yes | — | Extra GIDs |
| `sysctls` | yes | — | Namespaced kernel parameters |
| `capabilities.add` / `.drop` | — | yes | Linux capabilities ([15](15-docker-security.md#3-capabilities-root-split-into-pieces)) |
| `privileged` | — | yes | All capabilities + host devices |
| `allowPrivilegeEscalation` | — | yes | `false` = the process can't gain more privileges than it started with (setuid binaries) |
| `readOnlyRootFilesystem` | — | yes | Container's own filesystem is read-only; write to mounted volumes only |

**The rule:** anything about **one process** (capabilities, privileged, read-only root) is container level only; anything about **volumes and the Pod as a whole** (fsGroup, sysctls) is Pod level only; **user and group** can be either.

Discovery during the exam:

```bash
k explain pod.spec.securityContext
k explain pod.spec.containers.securityContext
k explain pod.spec.containers.securityContext.capabilities
```

## 2. Writing it

There's no `kubectl run` flag. Generate, then add the block:

```bash
k run web --image=busybox $do -- sleep 3600 > web.yaml
```

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: web
spec:
  securityContext:                  # Pod level
    runAsUser: 1000
    fsGroup: 2000
  containers:
  - name: web
    image: busybox
    command: ["sleep", "3600"]
    securityContext:                # container level: overrides runAsUser above
      runAsUser: 3000
      allowPrivilegeEscalation: false
      readOnlyRootFilesystem: true
      capabilities:
        add: ["NET_ADMIN", "SYS_TIME"]   # no CAP_ prefix
        drop: ["ALL"]                    # drop is applied first, then add
```

In a Deployment both blocks go under `spec.template.spec`. Most fields can't be changed on a running Pod: `k replace --force -f web.yaml`.

## 3. Verify

```bash
k exec web -- id                              # uid=3000 gid=... groups=2000
k exec web -- whoami                          # may print "unknown uid" if the image has no such user: fine
k exec web -- grep Cap /proc/1/status         # CapEff: decode with capsh --decode on a node
k exec web -- touch /test                     # Read-only file system = readOnlyRootFilesystem works
k exec web -- date -s '2030-01-01'            # needs SYS_TIME AND a root process (see below)
k get pod web -o jsonpath='{.spec.containers[0].securityContext}'
```

**Capabilities only act for root.** Kubernetes puts added capabilities in the container's capability sets, but a process running as a non-root UID doesn't get them as *effective* capabilities. `runAsUser: 3000` plus `SYS_TIME` passes any check of the spec, but `date -s` still fails. To demonstrate a capability, run that container as root (omit `runAsUser`) and add only what it needs.

**When it doesn't start:**

| Symptom | Cause |
|---|---|
| `CreateContainerConfigError`, event `container has runAsNonRoot and image will run as root` | `runAsNonRoot: true` but no `runAsUser` and the image's user is root. Set `runAsUser` |
| `CrashLoopBackOff`, logs `Permission denied` / `Read-only file system` | The app needs to write somewhere: mount an `emptyDir` there, or it needs to run as a user that owns its files |
| Pod rejected at creation: `violates PodSecurity "restricted"` | The namespace enforces a Pod Security Standard (below) |

## 4. The administrator's side: enforcing it

Developers write securityContexts; administrators make them **required**. The built-in way is **Pod Security Admission**: label a namespace and the API server rejects Pods that don't meet the level.

```bash
k label ns dev pod-security.kubernetes.io/enforce=restricted     # reject
k label ns dev pod-security.kubernetes.io/warn=baseline          # only warn
k get ns --show-labels | grep pod-security
```

| Level | Allows |
|---|---|
| `privileged` | Anything |
| `baseline` | Blocks the known escalations: `privileged`, host namespaces, hostPath, adding most capabilities |
| `restricted` | Also requires `runAsNonRoot: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: ["ALL"]`, `seccompProfile: RuntimeDefault` |

Details and policy engines are CKS material; for the CKA, recognize the rejection message and know where the label is.

## 5. Corrections to the slides

| Slide or lecture | Correct |
|---|---|
| "Specify a list of capabilities to add to the pod" | To the **container**: the Pod-level securityContext has no `capabilities` field (the slide's note says so) |
| `runAsUser` example with the `ubuntu` image and no other changes | Works, but UID 1000 has no home directory or name in that image; tools that need a writable home may fail. Not a securityContext problem |

---

## Exam angle

- **Typical task:** "Pod X must run as user 1000 / group 3000, and container Y must have `SYS_TIME`." Generate with `$do`, add Pod-level `runAsUser`/`runAsGroup` and container-level `capabilities.add`, apply, verify with `k exec -- id`.
- **Put capabilities in the right place.** `spec.securityContext.capabilities` is rejected (`unknown field`); it belongs in `spec.containers[].securityContext`.
- **Editing a running Pod fails** for these fields. Use `k replace --force -f`, or `k edit` and then apply the saved copy from `/tmp/kubectl-edit-*.yaml`.
- **Curriculum note:** security contexts are a CKAD competency and a major CKS topic. The CKA curriculum doesn't name them, but labs and mocks include quick tasks like the one above; it's worth having the field table cold.

## References

- [Configure a Security Context for a Pod or Container](https://kubernetes.io/docs/tasks/configure-pod-container/security-context/) — "Set the security context for a Pod", "for a Container", "Set capabilities for a Container" (copy-ready YAML)
- [Pod Security Admission](https://kubernetes.io/docs/concepts/security/pod-security-admission/) — namespace labels and modes
- [Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/) — what `baseline` and `restricted` require

## Related notes

- CKAD: [Security contexts](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/02-configuration/07-security-contexts.md) — the developer's view
