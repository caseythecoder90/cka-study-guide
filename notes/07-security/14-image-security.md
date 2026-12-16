# 14 — Image Security

Every container starts from an image pulled from a **registry**. Image security on the CKA comes down to three things: reading an image name correctly, pulling from a **private registry** with credentials, and fixing a Pod stuck in `ImagePullBackOff`.

---

## 1. Reading an image name

```text
registry.example.com:5000 / apps / internal-app : 1.4
└──── registry (+port) ─┘  └path┘ └─ repository ┘ └tag┘      or  @sha256:<digest>
```

| Part | If omitted | Example |
|---|---|---|
| Registry host | `docker.io` (Docker Hub) | `registry.k8s.io`, `ghcr.io`, `registry.example.com` |
| Account / path | `library` (Docker Hub's official images) | `apps`, `bitnami`, `my-team/backend` |
| Tag | `latest` | `1.27`, `v2.3.1-alpine` |
| Digest | — | `@sha256:1ff6...`: an exact, unchangeable image. Wins over a tag if both are given |

So `nginx` = `docker.io/library/nginx:latest`, and `bitnami/redis:7.2` = `docker.io/bitnami/redis:7.2`. A first part containing a `.` or `:` (or `localhost`) is read as a registry host.

**`imagePullPolicy`** decides whether the node pulls again. If you don't set it, it's filled in when the Pod is created:

| Image | Default policy |
|---|---|
| No tag, or `:latest` | `Always`: pull on every container start |
| Any other tag, or a digest | `IfNotPresent`: use the node's copy if it has one |
| (set by hand) `Never` | Only the node's copy; fails if missing |

## 2. Who pulls the image

Not Docker. The **kubelet** on the node where the Pod is scheduled asks the **container runtime** (containerd on current clusters, [02-02](../02-core-concepts/02-docker-vs-containerd.md)) through CRI to pull the image, passing any credentials it has. The registry sees a request from the **node**, not from you or the API server.

![Three sources of registry credentials: the Pod's imagePullSecrets naming a Secret of type kubernetes.io/dockerconfigjson in the Pod's namespace; a ServiceAccount's imagePullSecrets, copied into every Pod that uses that ServiceAccount when the Pod is created; or node-level configuration (a kubelet credential provider for ECR, ACR or Artifact Registry, or containerd's registry config) that needs no Secret. All feed the kubelet on the node, which passes image and credentials over CRI to containerd, which pulls over HTTPS from the registry, for example registry.example.com/apps/internal-app:1.4. An image name with no host means docker.io](./diagrams/13-image-pull-credentials.svg)

## 3. Pulling from a private registry

**Step 1: a Secret with the registry login.**

```bash
k create secret docker-registry regcred -n dev \
  --docker-server=registry.example.com \
  --docker-username=registry-user \
  --docker-password='s3cret' \
  --docker-email=registry-user@example.com          # optional
```

This creates a Secret of type `kubernetes.io/dockerconfigjson` holding a `.dockerconfigjson` key: the same format as `~/.docker/config.json`. `--docker-server` must match the registry part of the image name exactly.

**Step 2: reference it from the Pod.**

```yaml
spec:
  containers:
  - name: app
    image: registry.example.com/apps/internal-app:1.4
  imagePullSecrets:                 # Pod spec level, next to containers
  - name: regcred                   # same namespace as the Pod
```

On a Deployment it goes in `spec.template.spec.imagePullSecrets`. `k explain pod.spec.imagePullSecrets` if you forget where.

**Or attach it to a ServiceAccount** so every Pod using it gets the Secret without editing each spec ([13](13-service-accounts.md)):

```bash
k patch serviceaccount default -n dev -p '{"imagePullSecrets": [{"name": "regcred"}]}'
```

The admission controller copies it into Pods **when they are created**: restart existing Pods to pick it up.

**How companies usually do it.** In a CI/CD pipeline the build pushes the image to an internal registry, and the deploy step writes that registry's full name into the manifest. The cluster side is set up once by the administrators, usually one of:
- a pull Secret in each namespace, attached to the namespace's ServiceAccounts (often by automation),
- a **kubelet credential provider** on every node that fetches short-lived registry tokens itself (the standard on EKS, AKS, GKE),
- containerd configured on every node with the registry's credentials or mirror address (`/etc/containerd/config.toml`, `/etc/containerd/certs.d/<host>/hosts.toml`).

The last two need no Secret in the Pod at all, which is why many app manifests at work never mention `imagePullSecrets`.

## 4. Troubleshooting a pull

Order: Pod status → events → the image name → the Secret → try the pull on the node.

```bash
k get pod web -n dev                         # ErrImagePull, then ImagePullBackOff (retries with growing delay)
k describe pod web -n dev | tail -20         # Events: the registry's actual error
```

| Event message contains | Cause | Fix |
|---|---|---|
| `not found`, `manifest unknown` | Wrong name or tag | Fix the image: `k set image deploy/web app=<correct>` |
| `pull access denied`, `unauthorized`, `401` | No credentials, or wrong ones | Check `imagePullSecrets` is set, in the same namespace, and that the Secret's server matches the image's host |
| `no such host`, `i/o timeout` | Registry name wrong or unreachable from the node | Check the host, DNS and network from the node |
| `x509: certificate signed by unknown authority` | Registry uses a CA the node doesn't trust | Node-level containerd config (administrator task) |

```bash
k get secret regcred -n dev -o jsonpath='{.data.\.dockerconfigjson}' | base64 -d   # server, user, auth
crictl pull --creds registry-user:'s3cret' registry.example.com/apps/internal-app:1.4   # on the node
crictl images | grep internal-app
```

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| "Pulled and run by the Docker runtime" | The kubelet asks the CRI runtime, normally containerd. Docker Engine support (dockershim) was removed in 1.24 |
| `--docker-server= private-registry.io` (space after `=`) | No space: `--docker-server=private-registry.io`. With the space the value is empty and the rest becomes a stray argument |
| `gcr.io/kubernetes-e2e-test-images/dnsutils` | Kubernetes' images moved to `registry.k8s.io`; that gcr.io path is frozen. The DNS debugging Pod in the docs now uses `registry.k8s.io/e2e-test-images/agnhost:2.39` |
| `--docker-email` listed as required | Optional |

---

## Exam angle

- **"Pod uses an image from a private registry; make it run":** `k create secret docker-registry` in the Pod's namespace, add `imagePullSecrets`, recreate the Pod (`k replace --force -f`) or let the Deployment roll out. Verify `k get pod` shows `Running`.
- **"Why is this Pod not starting?"** `k describe pod` events first. A typo in the image or tag is the most common planted fault.
- **Generator name vs type:** `docker-registry` is the generator's name, but the Secret type is `kubernetes.io/dockerconfigjson`. Don't create a `generic` Secret for this.
- **Trap:** the Secret in a different namespace from the Pod. `imagePullSecrets` can't cross namespaces.

## References

- [Images](https://kubernetes.io/docs/concepts/containers/images/) — "Image names", "Image pull policy" (defaulting), "Using a private registry", "Kubelet credential provider"
- [Pull an Image from a Private Registry](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/) — `kubectl create secret docker-registry` and a Pod with `imagePullSecrets`
- [Configure Service Accounts for Pods](https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/) — "Add ImagePullSecrets to a service account"

## Related notes

- CKAD: [Container images and Docker](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/02-configuration/01-container-images-docker.md) — building and naming images
- CKAD: [Secrets](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/02-configuration/05-secrets.md) — Secret types, including `docker-registry`
