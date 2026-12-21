# Discovery: api-resources, explain, help

Finding resources, fields and flags without leaving the terminal. Chapter: [02-19 kubectl explain](../02-core-concepts/19-kubectl-explain.md).

## What does the cluster serve?

```bash
kubectl api-resources                            # NAME, SHORTNAMES, APIVERSION, NAMESPACED, KIND
kubectl api-resources | grep -i <kind>
kubectl api-resources --namespaced=true
kubectl api-resources --namespaced=false
kubectl api-resources --api-group=apps
kubectl api-resources --verbs=list
kubectl api-resources -o wide                    # + VERBS, CATEGORIES
kubectl api-versions                             # group/version pairs
```

## What fields does an object have?

```bash
kubectl explain pods
kubectl explain pods.spec
kubectl explain pods.spec.containers
kubectl explain pods.spec.containers.livenessProbe.httpGet
kubectl explain deploy.spec.strategy.rollingUpdate
kubectl explain deployments --api-version=apps/v1
```

## Where does a field live?

```bash
kubectl explain pods --recursive | less
kubectl explain pods --recursive | grep -i toleration
kubectl explain pods.spec.containers --recursive | grep -A5 securityContext
kubectl explain pods --recursive --max-depth=2
```

## How do I use a command?

```bash
kubectl create --help                            # what can be generated
kubectl create deployment --help
kubectl create service nodeport --help
kubectl run --help
kubectl rollout undo --help
kubectl options                                  # global flags
```

## Custom resources (CRDs)

Chapter: [07-19](../07-security/19-custom-resource-definitions.md).

```bash
k get crd                                        # every CRD; grep an add-on's group
k describe crd <plural>.<group>
k api-resources --api-group=<group>              # names, short names, scope
k explain <kind>.spec --recursive                # fields from the CRD schema
k get <plural> -A
k get <shortname> <name> -o yaml
k delete crd <plural>.<group>                    # deletes every object of that kind
```

## Custom controllers

Chapter: [07-20](../07-security/20-custom-controllers.md).

```bash
k get <plural> <name> -o yaml                    # status, conditions, metadata.finalizers
k describe <plural> <name>                       # events from the controller
k get deploy -A | grep -i <controller>
k -n <ns> logs deploy/<controller> --tail=50
k auth can-i list <plural>.<group> --as system:serviceaccount:<ns>:<sa> -A
k get lease -n <ns>                              # leader election
k patch <plural> <name> --type=merge -p '{"metadata":{"finalizers":null}}'   # last resort: skips cleanup
```

## Operators

Chapter: [07-21](../07-security/21-operator-framework.md).

```bash
helm install <rel> <chart> -n <ns> --create-namespace --set crds.enabled=true   # check the chart's CRD flag
kubectl apply -f <release-manifest>.yaml
k get crd | grep <group>                          # what it installed
k get deploy,pods -n <ns>                         # controller running
k api-resources --api-group=<group>
k get <kind> -A                                   # READY / status of your custom resources
k get csv -n <ns>                                 # OLM only: Succeeded = installed
k get subscription,installplan -n <ns>            # OLM only
```
