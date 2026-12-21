# 20 — Custom Controllers

A CRD ([19](19-custom-resource-definitions.md)) lets you store `FlightTicket` objects; on its own nothing acts on them. A **custom controller** is the program that does: it watches FlightTickets through the API server and, for each one, makes the real world match the `spec` (book the flight, create Deployments, Secrets, DNS records), then reports back in `status`.

You won't write a controller on the CKA. You'll **install, run and troubleshoot** them, so this chapter is about how they work and where to look when one misbehaves.

---

## 1. The reconcile loop

![Inside the controller Pod (a Deployment with a ServiceAccount and RBAC): an informer lists and watches FlightTicket objects through kube-apiserver and keeps a local cache; add, update and delete events put namespace/name keys on a work queue; Reconcile takes a key, reads the desired state from spec, observes the actual state, acts on the difference by creating, updating or deleting what it manages (Deployments, Services, Secrets with ownerReferences, or an external API), and writes status and events back to the API server. On an error, or to check again later, it puts the key back on the queue](./diagrams/19-reconcile-loop.svg)

Every controller, built-in or custom, runs the same loop:

1. **Watch** the kinds it cares about through the API server (an *informer*: one list, then a stream of changes into a local cache). Controllers never read etcd directly.
2. **Queue** the name of each object that changed.
3. **Reconcile** one name at a time: read the desired state (`spec`), look at what actually exists, create/update/delete to close the gap.
4. **Write `status`** and events so people can see what happened.
5. **Requeue** on error or to check again later.

Two properties make it reliable:
- **Level-based, not event-based.** Reconcile compares desired vs actual every time; it doesn't depend on having seen every event. A controller that was down for an hour catches up on restart.
- **Idempotent.** Running it twice with nothing changed does nothing. "Create the booking" means "create it if it doesn't exist yet".

**Cleanup:** objects a controller creates get an `ownerReference` pointing at the custom resource, so deleting the resource lets the garbage collector delete them. For things outside the cluster (the flight booking) the controller adds a **finalizer**: deletion waits until the controller has cancelled the booking and removed the finalizer.

## 2. Building one

The course uses [kubernetes/sample-controller](https://github.com/kubernetes/sample-controller): a `Foo` custom resource whose controller creates a Deployment per Foo. It's written in Go with **client-go** (informers, work queue, generated typed clients). You'd copy it, change the types and the reconcile logic:

```bash
git clone https://github.com/kubernetes/sample-controller && cd sample-controller
go build -o sample-controller .
./sample-controller -kubeconfig=$HOME/.kube/config     # runs on your laptop against the cluster: development only
```

In practice people use a framework that generates the boilerplate (CRD YAML from Go types, RBAC, Dockerfile, deploy manifests):

| Framework | Language |
|---|---|
| Kubebuilder / controller-runtime, Operator SDK | Go |
| Java Operator SDK | Java |
| kopf | Python |

## 3. Running one in the cluster

A controller ships as an image and runs as a normal workload, usually in its own namespace:

| Piece | Why |
|---|---|
| **Deployment** | Runs the controller Pod(s); restarts it if it crashes |
| **ServiceAccount** | Its identity to the API server ([13](13-service-accounts.md)) |
| **ClusterRole + ClusterRoleBinding** | Permission to watch its custom resources, write `<plural>/status`, and manage what it creates (deployments, secrets) ([12](12-cluster-roles.md)) |
| **Lease** (`coordination.k8s.io`) | Leader election when several replicas run: only the leader reconciles |
| **Secret** | Credentials for external APIs it calls |

Installing an add-on with Helm or a manifest ([19](19-custom-resource-definitions.md)) creates all of this plus the CRDs. That bundle is what the next chapter calls an **operator**.

## 4. Troubleshooting a custom resource that "does nothing"

Order: the object → its controller → the controller's permissions.

```bash
k get ft my-ticket -o yaml                          # status and conditions: what the controller last said
k describe ft my-ticket                             # Events from the controller
k get deploy -A | grep -i <controller>              # is a controller installed and running?
k -n <ns> logs deploy/<controller> --tail=50        # reconcile errors
k auth can-i list flighttickets.flights.com \
  --as system:serviceaccount:<ns>:<sa> -A           # forbidden errors in logs? check RBAC
k get lease -n <ns>                                 # who is leader (several replicas)
```

| Symptom | Likely cause |
|---|---|
| Object created, `status` empty, no events | No controller installed, or it isn't running |
| Logs: `... is forbidden: User "system:serviceaccount:..."` | Missing RBAC for the controller's ServiceAccount |
| Object stuck in `Terminating` | A finalizer the controller never removed (controller gone or failing). Fix the controller; removing the finalizer by hand (`k patch ft my-ticket --type=merge -p '{"metadata":{"finalizers":null}}'`) skips its cleanup, so external resources may be left behind |

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| Controller "monitors ETCD" | It watches through the **API server**; only kube-apiserver talks to etcd |
| `apps.SchemeGroupVersion.WithKind("FlightTicket")` | `apps` is the built-in group for Deployments; a FlightTicket controller uses its own `flights.com/v1` group version |
| Comment `// Call BookFlightAPIReplicaSet` | Leftover from the ReplicaSet controller code it was copied from; the function only calls the booking API |
| Controller packaged as a "Docker image" in a Pod | A container image, run by a **Deployment** (with a ServiceAccount and RBAC), not a bare Pod |

---

## Exam angle

- **No Go on the exam.** Expect "install this operator / controller", "check that the custom resource was reconciled", or "why isn't it working".
- **Fastest check:** the custom resource's `status` and events, then the controller Deployment's logs.
- **Forbidden in the controller logs** = an RBAC task: bind the right ClusterRole to its ServiceAccount, verify with `k auth can-i --as system:serviceaccount:<ns>:<sa>`.
- **Trap:** a resource stuck in `Terminating` because of a finalizer. Look at `metadata.finalizers` before forcing anything.

## References

- [Controllers](https://kubernetes.io/docs/concepts/architecture/controller/) — the controller pattern, desired vs current state, ways of running controllers
- [Custom Resources](https://kubernetes.io/docs/concepts/extend-kubernetes/api-extension/custom-resources/) — "Custom controllers"
- [kubernetes/sample-controller](https://github.com/kubernetes/sample-controller) — the reference controller the course builds on

## Related notes

- CKAD: [Custom controllers](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/13-custom-controllers.md) — the developer's view
