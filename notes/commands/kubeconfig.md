# Kubeconfig commands

Chapter: [07-08 Kubeconfig](../07-security/08-kubeconfig.md). Example file: [`examples/kubeconfig/multi-cluster-oidc.yaml`](../../examples/kubeconfig/multi-cluster-oidc.yaml).

Which file: `--kubeconfig` > `$KUBECONFIG` (merged list) > `~/.kube/config`.

## Look

```bash
k config view                       # merged; data redacted
k config view --minify              # current context only
k config view --raw                 # with certificate data and tokens
k config view --flatten > one.yaml  # merge KUBECONFIG files into one
k config get-contexts               # * = current; NAMESPACE column
k config current-context
k config get-clusters
k config get-users
k config view --minify -o jsonpath='{..namespace}'   # current namespace
```

## Switch

```bash
k config use-context admin@production           # persistent (writes current-context)
k --context dev@development get pods            # one command only
k config set-context --current --namespace=finance
k get pods -n marketing                         # one command only
k get nodes --kubeconfig /root/my-kube-config
k config use-context research --kubeconfig /root/my-kube-config
```

## Build

```bash
k config set-cluster production --server=https://172.17.0.51:6443 --certificate-authority=/etc/kubernetes/pki/ca.crt --embed-certs=true
k config set-credentials admin --client-certificate=admin.crt --client-key=admin.key --embed-certs=true
k config set-credentials dev-user --token=<token>
k config set-context admin@production --cluster=production --user=admin --namespace=finance
```

## Remove and rename

```bash
k config rename-context old new
k config delete-context dev@development
k config delete-cluster development
k config delete-user dev-user
k config unset users.dev-user
```

## Read embedded certificate data

```bash
k config view --raw -o jsonpath='{.users[?(@.name=="admin")].user.client-certificate-data}' | base64 -d | openssl x509 -noout -subject
```

## kubectx and kubens (not on the exam machine)

Chapter: [07-18](../07-security/18-kubectx-and-kubens.md).

```bash
kubectx                      # list / pick (fzf) contexts      = k config get-contexts
kubectx prod                 # switch                           = k config use-context prod
kubectx -                    # previous context
kubectx prod=<long-name>     # rename                           = k config rename-context <long-name> prod
kubectx -s staging           # shell scoped to one context
kubectx -r prod              # read-only shell
kubens payments              # set namespace                    = k config set-context --current --namespace=payments
kubens -                     # previous namespace
kubens -c                    # current namespace                = k config view --minify -o jsonpath='{..namespace}'
```
