# 08 — Kubeconfig

Every `kubectl` command needs three things: **which API server**, **how to trust it** (its CA), and **who you are** (your credentials). Without a kubeconfig you'd type them every time:

```bash
kubectl get pods --server https://my-kube-playground:6443 \
  --client-key admin.key --client-certificate admin.crt --certificate-authority ca.crt
```

A **kubeconfig** file stores them, for any number of clusters and identities, and remembers which combination to use.

**A kubeconfig doesn't create users or grant anything.** It only stores credentials you already have (a certificate from the Certificates API ([07](07-certificates-api.md)), a token, a login plugin) and labels them. Who you are is decided by the credential; what you may do is decided by RBAC on the cluster.

---

## 1. Which file kubectl reads

| Priority | Source |
|---|---|
| 1 | `--kubeconfig <file>` on the command |
| 2 | The `KUBECONFIG` environment variable: one file, or several separated by `:` (`;` on Windows), **merged** |
| 3 | `~/.kube/config` (`$HOME/.kube/config`) |

```bash
export KUBECONFIG=~/.kube/config:~/work/clusters.yaml    # merge two files for this shell
kubectl config view --flatten > merged.yaml              # write the merged result to one file
```

On a kubeadm control plane, `/etc/kubernetes/admin.conf` is the admin kubeconfig; copy it to `~/.kube/config` to use `kubectl` as admin.

## 2. The three sections, and current-context

![A kubeconfig has three lists. clusters: production at https://172.17.0.51:6443 and development at https://10.0.0.20:6443, each a server URL plus the CA to trust. users: admin with a client certificate and key, dev-user with a token. contexts join one cluster with one user and optionally a namespace: admin@production with namespace finance, dev@development with the default namespace. current-context: admin@production points at the context kubectl uses when no --context is given](./diagrams/05-kubeconfig-structure.svg)

| Section | Holds | Fields |
|---|---|---|
| `clusters` | Where to connect and which CA to trust | `server`, `certificate-authority` (a file) or `certificate-authority-data` (base64, inline) |
| `users` | Credentials | `client-certificate` + `client-key` (or `-data` versions), or `token`, or `exec` / `auth-provider` (a login plugin) |
| `contexts` | A **name** for one cluster + one user, plus an optional default **namespace** | `cluster`, `user`, `namespace` |
| `current-context` | The context used when you don't name one | One context name, at the **top level** of the file |

The names in `users` are just labels inside this file: `admin` here doesn't have to match the user name the cluster sees (that comes from the certificate's CN or the token).

```yaml
apiVersion: v1
kind: Config
current-context: admin@production          # top level, not inside a context

clusters:
- name: production
  cluster:
    server: https://172.17.0.51:6443
    certificate-authority: /etc/kubernetes/pki/ca.crt

contexts:
- name: admin@production
  context:
    cluster: production
    user: admin
    namespace: finance                     # inside context:, next to cluster and user

users:
- name: admin
  user:
    client-certificate: /home/admin/admin.crt
    client-key: /home/admin/admin.key
```

**Files or inline data.** `certificate-authority`, `client-certificate` and `client-key` point to files: use **absolute paths** (relative ones are resolved from the kubeconfig's own directory). The `-data` versions (`certificate-authority-data`, `client-certificate-data`, `client-key-data`) hold the file's content base64-encoded on one line (`base64 -w0 ca.crt`), so the kubeconfig is self-contained. kubeadm's `admin.conf` uses `-data`. To read one back: `echo <data> | base64 -d`.

## 3. The commands

**See what's there:**

```bash
k config view                      # merged config; certificate data shown as DATA+OMITTED / REDACTED
k config view --minify             # only what the current context uses
k config view --raw                # including the real certificate data and tokens
k config get-contexts              # * marks the current one; shows each context's namespace
k config get-contexts -o name
k config current-context
k config get-clusters
k config get-users
```

**Switch context:**

```bash
k config use-context admin@production       # writes current-context into the file: stays for later commands
k --context dev@development get pods        # this command only; current-context unchanged
```

**Namespaces:**

```bash
k config set-context --current --namespace=finance     # default namespace for the current context
k config set-context dev@development --namespace=dev   # for another context
k get pods -n marketing                                 # this command only
k config view --minify -o jsonpath='{..namespace}'      # which namespace am I in?
```

`set-context --current --namespace` is the usual way to "switch namespace". It edits the context's `namespace:` field, so it lasts until you change it again.

**Build entries:**

```bash
k config set-cluster production --server=https://172.17.0.51:6443 \
  --certificate-authority=/etc/kubernetes/pki/ca.crt --embed-certs=true
k config set-credentials admin --client-certificate=admin.crt --client-key=admin.key --embed-certs=true
k config set-credentials dev-user --token=<token>
k config set-context admin@production --cluster=production --user=admin --namespace=finance
k config use-context admin@production
```

`--embed-certs=true` copies the file's content into the `-data` field, so the kubeconfig keeps working if the files move.

**Rename and remove:**

```bash
k config rename-context old-name new-name
k config delete-context dev@development
k config delete-cluster development
k config delete-user dev-user
k config unset users.dev-user                # remove any entry or field by path
```

**Use another file for one command:**

```bash
k get nodes --kubeconfig /root/my-kube-config
k config use-context research --kubeconfig /root/my-kube-config   # changes current-context in that file
```

## 4. A real-world kubeconfig: tokens instead of certificates

Company clusters rarely give people certificates. Users log in through the company's identity provider (OIDC: ADFS, Azure AD, Okta, Keycloak), and the kubeconfig holds **tokens**. See [`examples/kubeconfig/multi-cluster-oidc.yaml`](../../examples/kubeconfig/multi-cluster-oidc.yaml), a made-up file in the shape such setups usually have:

| What you see | What it means |
|---|---|
| Many `clusters`, often **without** `certificate-authority-data` | The API servers use certificates from a CA the operating system already trusts, so kubectl uses the system trust store |
| One `users` entry **per cluster**, named `<cluster>/<you>` | The same person, with a separate login (separate tokens) for each cluster |
| `auth-provider: name: oidc` with `id-token` and `refresh-token` | The **id-token** is a JWT sent as the bearer token on every request, valid for minutes. When it expires, kubectl uses the **refresh-token** to get a new one from `idp-issuer-url`, and writes it back into the file |
| `exec:` with `command: kubectl` `args: [oidc-login, get-token, ...]` | The current replacement for `auth-provider`: kubectl runs a helper (here the `kubelogin` plugin) that returns a token. The in-tree `auth-provider` plugins are legacy; Azure and GCP ones were removed in kubectl 1.26 |
| Several contexts for the **same cluster and user**, differing only by `namespace` | Shortcuts: `use-context dev-east-01-orders` instead of adding `-n orders-dev` to every command |
| Long generated context names (`api.<cluster>/<user>`) | Written by a login tool; the short names were added by hand with `set-context` or `rename-context` |

On the cluster side, the API server is configured to trust tokens from that issuer (`--oidc-issuer-url` and related flags, or an `AuthenticationConfiguration` file), and RBAC binds the user or their groups from the token.

**A kubeconfig with tokens is a password file.** The refresh token in particular can mint new access tokens. Keep it out of Git, screenshots and chat, keep its permissions at `600`, and if it leaks, log out and in again (or ask for the token to be revoked).

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| "Certificates in KubeConfig" shows `namespace: finance` at the top level of the file | It belongs **inside** the context, next to `cluster` and `user` (the previous slide had it right). At the top level kubectl ignores it |
| Kubeconfig snippets titled `pod-definition.yaml` | A kubeconfig, not a Pod: usually `~/.kube/config` |
| `kubectl config use-context` shown printing the whole config | It prints one line: `Switched to context "prod-user@production".` |
| `kubectl config view –kubeconfig=...` | Two hyphens: `--kubeconfig` |

---

## Exam angle

- **Run the context or `ssh` command at the top of every task first.** Working on the wrong cluster is the most common way to lose a task you solved correctly.
- **"Set the current context to X in the kubeconfig at /root/my-kube-config":** `k config use-context X --kubeconfig /root/my-kube-config`. Check with `k config current-context --kubeconfig ...`.
- **"Fix the broken kubeconfig":** compare the server address and port with the real API server (`6443`), check the file paths exist, and that the context names a cluster and user that exist in the file. `k config view --kubeconfig <file>` shows the structure.
- **Prefer `--context` and `-n` per command** when you only need one command elsewhere; `use-context` and `set-context --current` change the file for every later command.
- **After creating a user with a CSR:** `set-credentials` with the key and certificate, `set-context`, then `k --context <name> auth whoami` to prove it works.

## References

- [Organizing cluster access using kubeconfig files](https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/) — contexts, the `KUBECONFIG` variable, merging rules, file references
- [Configure access to multiple clusters](https://kubernetes.io/docs/tasks/access-application-cluster/configure-access-multiple-clusters/) — building a kubeconfig step by step with `kubectl config set-*`
- [kubectl config](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_config/) — every subcommand
- [Authenticating](https://kubernetes.io/docs/reference/access-authn-authz/authentication/) — "OpenID Connect Tokens" and "client-go credential plugins" (the `exec` section)

## Related notes

- CKAD: [Kubeconfig](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/09-security/03-kubeconfig.md) — the developer's view
