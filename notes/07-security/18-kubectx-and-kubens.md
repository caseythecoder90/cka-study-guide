# 18 — kubectx and kubens

Two small open-source tools that make switching **contexts** (cluster + user) and **namespaces** a one-word command. They only edit your kubeconfig, the same way `kubectl config use-context` and `set-context --current --namespace` do ([08](08-kubeconfig.md)).

**They aren't on the exam machine.** Learn the `kubectl config` equivalents in section 3 for the CKA; use these tools on your own and work machines.

---

## 1. Install

| Platform | Command |
|---|---|
| macOS / Linux (Homebrew) | `brew install kubectx` (installs both) |
| Debian / Ubuntu | `sudo apt install kubectx` |
| Windows | `winget install --id ahmetb.kubectx && winget install --id ahmetb.kubens`, or `choco install kubens kubectx`, or `scoop bucket add main && scoop install main/kubens main/kubectx` |
| As kubectl plugins (Krew) | `kubectl krew install ctx && kubectl krew install ns`, then `kubectl ctx`, `kubectl ns` |
| Anything else | Download from the [releases page](https://github.com/ahmetb/kubectx/releases) and put both binaries on your `PATH` |

**Add `fzf`** (`brew install fzf`, `winget install fzf`) and running either command with no arguments opens a searchable menu: type a few letters of a long context name and press Enter. Tab completion works in bash, zsh and fish.

## 2. Commands

```bash
kubectx                          # list contexts (current highlighted); with fzf: interactive picker
kubectx prod-east                # switch context
kubectx -                        # back to the previous context
kubectx -c                       # print the current context
kubectx prod=arn:aws:eks:us-east-1:123456789012:cluster/prod   # rename a long context
kubectx short=.                  # rename the current context
kubectx -d old-cluster           # delete a context (not the cluster or user entries)
kubectx -u                       # unset current-context

kubens                           # list namespaces of the current context; with fzf: picker
kubens payments                  # set the current context's namespace
kubens -                         # back to the previous namespace
kubens -c                        # print the current namespace
kubens -u                        # back to "default"
```

**Shells for one context** (recent releases):

```bash
kubectx -s staging               # new shell that can only see "staging": exit to leave
kubectx -r prod                  # read-only shell for "prod": write operations are blocked
```

`-s` gives that shell its own minimal kubeconfig, so switching contexts in another terminal can't change what this one talks to. `-r` is a safety net when you only mean to look; it's a client-side guard, so real limits still come from RBAC ([11](11-rbac.md)).

## 3. Same thing with kubectl only (exam)

| kubectx / kubens | kubectl |
|---|---|
| `kubectx` | `kubectl config get-contexts` |
| `kubectx prod` | `kubectl config use-context prod` |
| `kubectx -c` | `kubectl config current-context` |
| `kubectx new=old` | `kubectl config rename-context old new` |
| `kubectx -d old` | `kubectl config delete-context old` |
| `kubens payments` | `kubectl config set-context --current --namespace=payments` |
| `kubens -c` | `kubectl config view --minify -o jsonpath='{..namespace}'` |
| `kubectx -` / `kubens -` | No equivalent: retype the name |

## 4. Working with many clusters

- **Rename the generated names once.** Cloud and login tools write names like `arn:aws:eks:...:cluster/prod` or `api.cluster.example.com/user`. `kubectx prod-east=<long name>` makes them typeable; the cluster and user entries stay as they are.
- **Keep one kubeconfig per cluster** and merge them per shell instead of editing one big file: `export KUBECONFIG=~/.kube/dev.yaml:~/.kube/prod.yaml` ([08](08-kubeconfig.md#1-which-file-kubectl-reads)). A broken file then breaks one cluster, not all of them.
- **Show the context in your prompt** with [kube-ps1](https://github.com/jonmosco/kube-ps1) (bash/zsh) or oh-my-posh (also PowerShell). Knowing which cluster you're on before you press Enter prevents most "ran it against prod" mistakes.
- **One terminal per cluster:** `kubectx -s` (or a per-terminal `KUBECONFIG`) so a switch in one window doesn't silently retarget the others. A plain `kubectx`/`use-context` changes the file, so **every** open terminal using that file follows it.
- **For a single command,** `kubectl --context prod -n payments get pods` changes nothing persistent; good for scripts.

---

## Exam angle

- **Not installed in the exam environment.** Use `kubectl config use-context <name>` from the task's first line, and `set-context --current --namespace` or `-n` per command.
- **Same trap either way:** switching context or namespace is persistent in the kubeconfig. Run the task's context command at the start of **every** task.

## References

- [kubectx and kubens on GitHub](https://github.com/ahmetb/kubectx) — installation, usage, interactive mode
- [Configure access to multiple clusters](https://kubernetes.io/docs/tasks/access-application-cluster/configure-access-multiple-clusters/) — the `kubectl config` commands these tools wrap
