# 21 — Operators and the Operator Framework

An **operator** is CRDs ([19](19-custom-resource-definitions.md)) plus the controller that reconciles them ([20](20-custom-controllers.md)), shipped as one package, for one application. The controller encodes what a human operator would do for that app: deploy it, scale it, upgrade it, back it up, restore it, fail over.

The course's example is the etcd operator:

| Custom resource | What its controller does |
|---|---|
| `EtcdCluster` (`size: 3`, `version`) | Creates and maintains a 3-member etcd cluster, replaces failed members, upgrades one member at a time |
| `EtcdBackup` | Takes a snapshot and uploads it |
| `EtcdRestore` | Restores a cluster from a snapshot |

Operators you're more likely to meet today: **cert-manager** (`Certificate`, `Issuer`), **Prometheus Operator** (`Prometheus`, `ServiceMonitor`), **CloudNativePG** (`Cluster` for PostgreSQL), **Strimzi** (`Kafka`), **Argo CD** (`Application`).

**"Operator Framework"** is also the name of a specific open-source project with three parts:

| Part | What it is |
|---|---|
| **Operator SDK** | Tooling to build operators (Go, Ansible, Helm based) |
| **OLM** (Operator Lifecycle Manager) | Installs and upgrades operators inside a cluster from catalogs |
| **OperatorHub.io** | A public catalog of operators, each with a capability level: Basic Install → Seamless Upgrades → Full Lifecycle → Deep Insights → Auto Pilot |

OLM is standard on OpenShift; on plain Kubernetes most operators are installed with **Helm** or a **release manifest**.

---

## 1. Installing an operator

![An operator is one package of CRDs (for example EtcdCluster, EtcdBackup, EtcdRestore) and a controller Deployment with its ServiceAccount and ClusterRole, which encodes the expert's runbook. It gets installed by a Helm chart (most common, for example with --set crds.enabled=true), a release manifest applied with kubectl apply, or OLM (Subscription, InstallPlan, ClusterServiceVersion; used by operatorhub.io and OpenShift). You then create custom resources such as kind EtcdCluster with size 3 and version 3.5, which the operator reconciles: it deploys, upgrades, backs up and restores](./diagrams/20-operator-install-paths.svg)

**Helm** (cert-manager as the example):

```bash
helm install cert-manager oci://quay.io/jetstack/charts/cert-manager \
  --version <version> --namespace cert-manager --create-namespace \
  --set crds.enabled=true                          # many charts install CRDs only when asked
```

**Release manifest:**

```bash
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/<version>/cert-manager.yaml
```

**OLM** (what operatorhub.io shows):

```bash
curl -sL https://github.com/operator-framework/operator-lifecycle-manager/releases/download/<version>/install.sh | bash -s <version>
kubectl create -f https://operatorhub.io/install/etcd.yaml   # a Subscription in namespace my-etcd
kubectl get csv -n my-etcd                                   # ClusterServiceVersion: Succeeded = installed
```

OLM adds its own CRDs: `CatalogSource` (a catalog), `Subscription` (I want operator X from channel Y), `InstallPlan` (the steps to install it), `ClusterServiceVersion` (an installed operator version), `OperatorGroup` (which namespaces it watches).

## 2. Checking an installed operator

Order: CRDs → controller → a test resource.

```bash
k get crd | grep cert-manager.io                    # 1. the CRDs it brought
k get deploy,pods -n cert-manager                   # 2. the controller is Running
k -n cert-manager logs deploy/cert-manager --tail=20
k api-resources --api-group=cert-manager.io         #    kinds, short names, scope
k explain certificate.spec                          # 3. fields for the resource you'll create
k apply -f certificate.yaml
k get certificate -A                                #    READY True = the operator reconciled it
k describe certificate <name>                       #    events if not
```

If the custom resource never gets a status, go through the troubleshooting table in [20](20-custom-controllers.md#4-troubleshooting-a-custom-resource-that-does-nothing): controller not running, RBAC, finalizers.

**Uninstalling:** remove the custom resources first (so the operator can clean up), then the operator. Deleting the CRDs deletes every object of those kinds.

## 3. Corrections to the slides

| Slide | Correct |
|---|---|
| etcd operator as the showcase | The original CoreOS etcd-operator was archived in 2020. The pattern is current; that project isn't. Use cert-manager or CloudNativePG to practice |
| "Operator Framework" for any CRD + controller bundle | That's an **operator**. Operator Framework is the specific SDK + OLM + OperatorHub project |
| `curl ... install.sh \| bash -s v0.32.0` | Fine for a lab; it runs a script from the internet as you, so read it first. `kubectl get csv` only works once OLM is installed |
| Controller code with `apps.SchemeGroupVersion` | As in [19](19-custom-resource-definitions.md#5-corrections-to-the-slides): an operator uses its own API group |

---

## Exam angle

- **Competency "CRDs, install and configure operators":** expect "install this operator with the given chart/manifest, then create a resource of its kind" or "list the CRDs installed by X".
- **Install, then verify in order:** `k get crd | grep <group>`, controller Pods Running, then create the custom resource and check its status.
- **Helm flags matter:** read the chart's values for the CRD switch (`crds.enabled`, `installCRDs`, ...). Without it the controller starts but its kinds don't exist ("no matches for kind").
- **Trap:** creating the custom resource before the CRD is established. Wait for `k get crd <name>` to exist, then apply.

## References

- [Operator pattern](https://kubernetes.io/docs/concepts/extend-kubernetes/operator/) — what operators are, example tasks, deploying them
- [Custom Resources](https://kubernetes.io/docs/concepts/extend-kubernetes/api-extension/custom-resources/) — CRDs and custom controllers together
- [OperatorHub.io](https://operatorhub.io/) and [Operator Framework](https://operatorframework.io/) — the catalog, OLM and Operator SDK

## Related notes

- CKAD: [Operator framework](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/14-operator-framework.md) — the developer's view
