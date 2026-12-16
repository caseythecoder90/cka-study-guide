# 15 — Container Security Basics (Docker)

The next chapter's `securityContext` is a set of switches for Linux features that container runtimes already use. This chapter explains those features with `docker run`, because its flags map one to one onto the Kubernetes fields. On a Kubernetes node the runtime is containerd, but the kernel mechanisms are the same.

---

## 1. A container is a process on the host

A container isn't a small VM: it's an ordinary process on the node, sharing the node's **one kernel**. What makes it look separate is kernel features:

| Feature | What it isolates or limits |
|---|---|
| **Linux namespaces** | What the process can *see*: PID (other processes), network (interfaces, IPs), mount (filesystem), UTS (hostname), IPC, user (UIDs) |
| **cgroups** | How much it can *use*: CPU, memory, PIDs. Where requests and limits end up ([03-07](../03-scheduling/07-resource-requirements.md)) |
| **Capabilities** | Which root powers the process has (section 3) |

**Linux namespaces are not Kubernetes namespaces.** A Kubernetes namespace groups API objects; a Linux namespace is a kernel boundary around a process. Containers in one Pod share the network namespace (same IP, `localhost`) but each has its own mount namespace.

![On the node, one Linux kernel is shared by everything. The host view, ps aux on the node, sees every process: systemd as PID 1, sshd, kubelet, containerd, containerd-shim as PID 3802, and the container's process as PID 3816 running sleep 3600 as root. The container view, ps aux inside its own PID namespace, sees only itself as PID 1 running sleep 3600 as root. It is the same process with two PIDs; UID 0 inside is UID 0 on the host, but with only 14 of root's capabilities unless the container is privileged](./diagrams/14-container-isolation.svg)

On a Kubernetes node you can see this yourself:

```bash
k run sleeper --image=busybox -- sleep 3600
k exec sleeper -- ps                      # PID 1 sleep 3600
# on the node running the Pod:
ps -ef | grep 'sleep 3600'                # the same process, a high PID, user root
crictl ps --name sleeper -q | xargs crictl inspect | grep '"pid"'   # its host PID
```

## 2. Which user the process runs as

By default the process runs as whatever user the **image** sets (`USER` in the Dockerfile), and if the image sets none, as **root (UID 0)**. Most public images don't set one.

```bash
docker run --user=1001 ubuntu sleep 3600      # override at run time
```

```dockerfile
FROM ubuntu
USER 1000                                    # bake it into the image
```

Run-time settings win over the image's `USER`. In Kubernetes the same choice is `securityContext.runAsUser` ([16](16-security-contexts.md)).

**Root in a container is real root (UID 0) on the host**, unless user namespaces are enabled (they map container root to an unprivileged host UID; off by default). A root process that escapes its namespaces, or writes to a mounted host directory, acts as root on the node. That's why "don't run as root" is the first rule.

## 3. Capabilities: root split into pieces

Linux splits root's power into about 40 **capabilities**. A process with UID 0 can only do what its capabilities allow. The runtime starts containers with a **short default list** and leaves out the dangerous ones.

| Default (containerd and Docker, 14) | Notably **not** given |
|---|---|
| `CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `FSETID`, `KILL`, `SETGID`, `SETUID`, `SETPCAP`, `SETFCAP`, `NET_BIND_SERVICE`, `NET_RAW`, `SYS_CHROOT`, `MKNOD`, `AUDIT_WRITE` | `SYS_ADMIN` (mount, almost everything), `NET_ADMIN` (interfaces, iptables, routes), `SYS_TIME` (set the clock), `SYS_PTRACE`, `SYS_MODULE`, `MAC_ADMIN`, `NET_BROADCAST`, ... |

The kernel calls them `CAP_SYS_ADMIN` etc.; Docker and Kubernetes take the name without `CAP_`. Full list: `man 7 capabilities` or `/usr/include/linux/capability.h`.

```bash
docker run --cap-add MAC_ADMIN ubuntu       # add one
docker run --cap-drop KILL ubuntu           # remove one
docker run --cap-drop ALL --cap-add NET_BIND_SERVICE nginx   # least privilege
docker run --privileged ubuntu              # ALL capabilities + all host devices: avoid
```

See what a running container has:

```bash
k exec <pod> -- grep Cap /proc/1/status     # CapEff: effective set, as a hex mask
capsh --decode=00000000a80425fb             # on the node: hex mask -> names
```

## 4. From Docker flags to Kubernetes

| `docker run` | Pod/container `securityContext` ([16](16-security-contexts.md)) |
|---|---|
| `--user=1001` | `runAsUser: 1001` |
| `--user=1001:3000` | `runAsUser: 1001` + `runAsGroup: 3000` |
| `--group-add 4000` | `supplementalGroups: [4000]` |
| `--cap-add NET_ADMIN` | `capabilities: {add: ["NET_ADMIN"]}` (container level only) |
| `--cap-drop ALL` | `capabilities: {drop: ["ALL"]}` |
| `--privileged` | `privileged: true` |
| `--read-only` | `readOnlyRootFilesystem: true` |

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| Capability names `DAC`, `NET_BIND`, `BROADCAST` | `DAC_OVERRIDE` (and `DAC_READ_SEARCH`), `NET_BIND_SERVICE`, `NET_BROADCAST` |
| `--privileged` shown with every box un-highlighted | `--privileged` grants **all** capabilities plus access to the host's devices, the opposite of locked down |
| Containers running "on Docker" | On a Kubernetes node the runtime is containerd; the namespaces, users and capabilities are the same |

---

## Exam angle

- **This chapter is the "why" for `securityContext`.** Tasks use the Kubernetes fields, never `docker run`; know which field matches which flag (table in section 4).
- **"Which user does this container run as?":** `k exec <pod> -- id` (or `whoami`). If the Pod sets nothing, it's the image's `USER`, often root.
- **Capability names drop `CAP_`:** `add: ["NET_ADMIN"]`, not `CAP_NET_ADMIN`.
- **On the node,** a container is just a process: `ps -ef`, `crictl ps`, `crictl inspect` show it.

## References

- [Security Context](https://kubernetes.io/docs/tasks/configure-pod-container/security-context/) — how users and capabilities are set in Kubernetes; "Set capabilities for a Container"
- [Linux kernel security constraints for Pods and containers](https://kubernetes.io/docs/concepts/security/linux-kernel-security-constraints/) — capabilities, privileged containers, user namespaces

## Related notes

- CKAD: [Docker security](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/02-configuration/06-docker-security.md) — the developer's view
