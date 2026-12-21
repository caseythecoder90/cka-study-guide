# 19 — Custom Resource Definitions (CRDs)

Every built-in kind works as a **resource + controller** pair. The resource (a Deployment) is desired state stored through the API server; a controller (the Deployment controller in kube-controller-manager, [02-06](../02-core-concepts/06-kube-controller-manager.md)) watches for it and makes reality match: creates a ReplicaSet, scales it, cleans up on delete.

A **CustomResourceDefinition** adds a new kind to the API with the same behavior: `kubectl get/apply/delete`, RBAC, `kubectl explain`, validation. A **custom controller** (next chapter) gives it meaning. Together they're how cert-manager, Argo CD, Prometheus Operator, Gateway API and most add-ons you'll install work.

![1. A CRD, applied by you or a Helm chart, named flighttickets.flights.com with kind FlightTicket, registers a new type and adds the path /apis/flights.com/v1/.../flighttickets to kube-apiserver. 2. Custom resources of kind FlightTicket with spec from, to and number are applied, listed and deleted with kubectl; the API server validates them against the CRD schema and stores them in etcd. 3. A custom controller running as a Pod receives watch events through the API, creates or deletes the booking in an external system (a booking API, DNS provider, cloud API or certificate authority) and writes status back. With no controller, the object is stored and nothing happens](./diagrams/18-crd-and-controller.svg)

**Do controllers really call outside APIs?** Yes, it's one of the main uses. The controller is an ordinary program in a Pod, so it can call anything it has network access and credentials for:

| Controller (what it watches) | What it calls |
|---|---|
| cert-manager (`Certificate`) | A certificate authority (Let's Encrypt), then stores the certificate in a Secret |
| ExternalDNS (Services, Ingresses, its `DNSEndpoint`) | Route 53, Cloud DNS, Cloudflare, to create DNS records |
| Crossplane, AWS Controllers for Kubernetes (`Bucket`, `DBInstance`) | The cloud provider's API, to create an S3 bucket or an RDS database |
| Argo CD (`Application`) | A Git repository, then applies the manifests it finds |

The course's `FlightTicket` calling a booking API is the same idea.

---

## 1. Without a CRD

```bash
k apply -f flightticket.yaml
# error: resource mapping not found for name: "my-flight-ticket" ...
#   no matches for kind "FlightTicket" in version "flights.com/v1"
#   ensure CRDs are installed first
```

The API server doesn't know the kind. The fix is the CRD, not the object.

## 2. The CRD

```yaml
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata:
  name: flighttickets.flights.com      # must be <plural>.<group>
spec:
  group: flights.com                   # objects use apiVersion: flights.com/<version>
  scope: Namespaced                    # or Cluster
  names:
    kind: FlightTicket                 # CamelCase singular: used in manifests
    singular: flightticket             # k get flightticket
    plural: flighttickets              # URL and k get flighttickets
    shortNames: [ft]                   # k get ft
  versions:
  - name: v1
    served: true                       # this version is available in the API
    storage: true                      # exactly one version is stored in etcd
    schema:
      openAPIV3Schema:                 # required: validates every object
        type: object
        properties:
          spec:
            type: object
            required: [from, to, number]
            properties:
              from:
                type: string
              to:
                type: string
              number:
                type: integer
                minimum: 1
                maximum: 10
          status:
            type: object
            properties:
              state:
                type: string
    subresources:
      status: {}                       # controller writes status separately from spec
    additionalPrinterColumns:          # extra kubectl get columns
    - name: From
      type: string
      jsonPath: .spec.from
    - name: To
      type: string
      jsonPath: .spec.to
    - name: State
      type: string
      jsonPath: .status.state
```

| Field | Rule |
|---|---|
| `metadata.name` | `<plural>.<group>`, otherwise the CRD is rejected |
| `group` | A DNS-style name you own (`flights.com`, `cert-manager.io`). Not a built-in group |
| `scope` | `Namespaced` (like Pods) or `Cluster` (like nodes). The CRD object itself is always cluster-scoped |
| `names` | `kind` for manifests; `plural` for URLs, RBAC rules and `kubectl get`; `singular` and `shortNames` as CLI aliases |
| `versions[]` | At least one; each `served` or not; **exactly one** `storage: true` |
| `schema.openAPIV3Schema` | Required in `apiextensions.k8s.io/v1`. Types: `object`, `string`, `integer`, `number`, `boolean`, `array`. Checks: `required`, `minimum`/`maximum`, `enum`, `pattern` |

Fields not in the schema are **pruned** (silently dropped) when the object is saved, so a typo in a field name disappears instead of failing.

## 3. The custom resource

```yaml
apiVersion: flights.com/v1             # <group>/<version> from the CRD
kind: FlightTicket
metadata:
  name: my-flight-ticket
spec:
  from: Mumbai
  to: London
  number: 2                            # 11 would be rejected: maximum 10
```

## 4. Commands

```bash
k apply -f flightticket-crd.yaml
k get crd                                        # all CRDs in the cluster
k get crd | grep flights                         # which CRDs an add-on installed: grep its group
k describe crd flighttickets.flights.com
k api-resources --api-group=flights.com          # NAME, SHORTNAMES, NAMESPACED, KIND
k explain flightticket.spec                      # works because of the schema
k explain flightticket.spec --recursive

k apply -f flightticket.yaml
k get ft                                         # NAME  FROM  TO  STATE  AGE
k get ft my-flight-ticket -o yaml
k delete ft my-flight-ticket
```

**Deleting the CRD deletes every object of that kind**, in every namespace, with no prompt. Uninstalling an add-on's CRDs throws away its data.

RBAC for custom resources works like any resource: `k create role ft-editor --verb=get,list,create --resource=flighttickets.flights.com` ([11](11-rbac.md)).

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| CRD extended by pasting a second `plural`/`shortNames`/`versions`/`schema` block at a different indentation | One `names` block and one `versions` list; `schema.openAPIV3Schema` sits inside the version item, indented under it. Section 2 has the full, valid YAML |
| `kubectl create flightticket-custom-definition.yml` | Needs `-f`: `kubectl create -f flightticket-custom-definition.yml` |
| Output `customresourcedefinition "FlightTicket" created` | Prints the CRD's name: `customresourcedefinition.apiextensions.k8s.io/flighttickets.flights.com created` |
| `kubectl get flightticket` shows a `STATUS` column | By default only `NAME` and `AGE`. Extra columns come from `additionalPrinterColumns`, and a status only appears once a controller writes one |
| `My-flight-ticket` in `kubectl get` output | Object names are lowercase: `my-flight-ticket` |
| Controller arrows reading from ETCD | Controllers watch through the **API server**; only kube-apiserver talks to etcd |
| Controller code `apps.SchemeGroupVersion.WithKind("FlightTicket")` | `apps` is the built-in Deployments group; the controller would use its own `flights.com/v1` group version |

---

## Exam angle

- **"Which CRDs does tool X install?" / "List the custom resources of kind Y":** `k get crd | grep <group>`, then `k get <plural> -A`.
- **"Create a CRD with these names and fields":** copy the CronTab example from the docs page, rename group, kind, plural, singular, shortNames and `metadata.name` (`<plural>.<group>`), adjust the schema. Check with `k api-resources --api-group=<group>`.
- **"Create an object of this custom kind":** `apiVersion` is `<group>/<version>`; read required fields with `k explain <kind>.spec`.
- **Operators** (CKA competency "CRDs, install and configure operators") are installed with Helm or a manifest; the install creates the CRDs and the controller Deployment. Next chapters.
- **Trap:** the CRD's `metadata.name` not matching `<plural>.<group>`, or two versions both marked `storage: true`.

## References

- [Extend the Kubernetes API with CustomResourceDefinitions](https://kubernetes.io/docs/tasks/extend-kubernetes/custom-resources/custom-resource-definitions/) — "Create a CustomResourceDefinition" (the CronTab YAML to copy), "Create custom objects", "Delete a CustomResourceDefinition", "Additional printer columns", "Subresources"
- [Custom Resources](https://kubernetes.io/docs/concepts/extend-kubernetes/api-extension/custom-resources/) — custom resources and custom controllers, when to use a CRD

## Related notes

- CKAD: [Custom resource definitions](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/12-custom-resource-definitions.md) — the developer's view
