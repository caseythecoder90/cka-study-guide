# 03 — CoreDNS Basics

**CoreDNS** is a DNS server in a single binary. It's what answers DNS queries in a Kubernetes cluster. Running it by hand on a plain host first makes its configuration file, the **Corefile**, easy to read later.

---

## 1. Running it on a host

```bash
curl -LO https://github.com/coredns/coredns/releases/download/v1.12.4/coredns_1.12.4_linux_amd64.tgz
tar -xzf coredns_1.12.4_linux_amd64.tgz        # one file: coredns
sudo ./coredns                                 # reads ./Corefile; port 53 needs root
sudo ./coredns -conf /etc/coredns/Corefile     # another location
```

Without a Corefile it starts, but knows no names.

The simplest source of names is a file in `/etc/hosts` format:

```text
.:53 {
    hosts /etc/hosts {
        reload 1m
        fallthrough
    }
    forward . /etc/resolv.conf {
        max_concurrent 1000
    }
    cache 30
    log
    errors
}
```

Test it by asking that server directly:

```bash
dig @192.168.1.100 +short web.mycompany.com
```

## 2. Reading a Corefile

A **server block** is `zone:port { ... }`. `.:53` means every name, on port 53; `mycompany.com:53` would only handle names under that domain. Each line inside turns on a **plugin**:

| Plugin | What it does |
|---|---|
| `hosts <file>` | Answers from a hosts-format file. `reload 1m`: how often to check the file for changes |
| `fallthrough` | An option **inside** a plugin: "if I don't know the name, pass it on". Without it, the lookup ends there with an error and `forward` is never asked |
| `forward . <server>` | Sends the remaining names (`.` = all) to another DNS server. A file name means "use the nameservers in that file" |
| `cache 30` | Keeps answers for up to 30 seconds |
| `log` | Prints every query. Off by default: turn it on when debugging |
| `errors` | Prints errors |

![A query for web.mycompany.com enters CoreDNS at the server block .:53. The cache plugin answers if the name was looked up recently. If not, the hosts plugin, or in a cluster the kubernetes plugin, answers if it's one of its names. If not, fallthrough passes it to forward, which asks the upstream DNS server](./diagrams/03-corefile-plugin-chain.svg)

**The order of the lines doesn't matter.** Plugins run in an order built into CoreDNS, so `cache` is checked first even if it's written last.

An unknown word stops the server: `Error during parsing: Unknown directive 'whoops'`. So does putting a block on one line: after `{`, start a new line.

## 3. The Corefile in a cluster

kubeadm runs CoreDNS as a **Deployment** in `kube-system`, behind the Service `kube-dns`. The Corefile is in the **ConfigMap** `coredns`:

```text
.:53 {
    errors
    health {
        lameduck 5s
    }
    ready
    kubernetes cluster.local in-addr.arpa ip6.arpa {
        pods insecure
        fallthrough in-addr.arpa ip6.arpa
        ttl 30
    }
    prometheus :9153
    forward . /etc/resolv.conf {
        max_concurrent 1000
    }
    cache 30 {
        disable success cluster.local
        disable denial cluster.local
    }
    loop
    reload
    loadbalance
}
```

It's the same structure, with **`kubernetes`** in place of `hosts`: it takes its names from Services and Pods through the API server. `cluster.local` is the cluster's domain. `forward` uses the node's `resolv.conf` ([02](02-dns-basics.md#7-in-a-pod)). `loop` stops CoreDNS if it finds itself forwarding to itself, and `reload` picks up changes to the Corefile. The two `disable` lines (since 1.32) turn off caching for cluster names, so new Services are found at once.

### How Pods reach it

Nothing has to be configured in a Pod:

| Piece | What it is | Where to look |
|---|---|---|
| CoreDNS Pods | Two replicas of the Deployment `coredns` | `k -n kube-system get deploy coredns` |
| A fixed address for them | The Service `kube-dns`, `10.96.0.10` | `k -n kube-system get svc kube-dns` |
| The setting that gives Pods this address | The **kubelet's** `clusterDNS` and `clusterDomain` | `/var/lib/kubelet/config.yaml` on each node |
| The result | `nameserver 10.96.0.10` and the `search` list | `/etc/resolv.conf` in the Pod |

The kubelet writes a Pod's `resolv.conf` **when it creates the Pod**. After changing `clusterDNS`, restart the kubelet and recreate the Pods. If the address there isn't that of the `kube-dns` Service, no name works in new Pods on that node, while CoreDNS itself is healthy.

CoreDNS learns about Services by watching the API server, with the ServiceAccount `coredns`. That's why there's no list of names to maintain.

### Changes you may be asked for

**Send one domain to another DNS server,** for example a company's internal one, by adding a second server block:

```text
mycompany.com:53 {
    errors
    cache 30
    forward . 10.150.0.1
}
```

**Answer to a second cluster domain** as well: add it to the `kubernetes` line, before `cluster.local`. Then `web.dev.svc.killer.test` works like `web.dev.svc.cluster.local`:

```text
    kubernetes killer.test cluster.local in-addr.arpa ip6.arpa {
```

**Add a fixed name** for something outside the cluster: a `hosts` block inside `.:53`. Don't forget `fallthrough`:

```text
    hosts {
        10.0.0.50 legacy.example.com
        fallthrough
    }
```

## 4. Commands

```bash
k -n kube-system get deploy,pods,svc -l k8s-app=kube-dns
k -n kube-system get cm coredns -o yaml > coredns-backup.yaml    # before any change
k -n kube-system edit cm coredns
k -n kube-system rollout restart deploy coredns                  # don't wait for reload
k -n kube-system logs -l k8s-app=kube-dns
```

| Symptom | Cause |
|---|---|
| CoreDNS Pods `CrashLoopBackOff` after an edit | Typo in the Corefile: the log names the line. Restore the backup |
| `CrashLoopBackOff`, log says `Loop ... detected` | The node's `resolv.conf` points at itself ([02](02-dns-basics.md#7-in-a-pod)) |
| Service names work, outside names don't | `forward`: is the upstream server reachable from the node? |
| CoreDNS Pods `Pending` or `ContainerCreating` on a new cluster | No CNI plugin installed yet |
| `Unknown directive 'proxy'` or `unknown property 'upstream'` in the log | An outdated Corefile: see section 5 |
| CoreDNS healthy, but no name works from Pods on one node | `clusterDNS` in that node's kubelet configuration |

How Service and Pod names are built is in [11](11-cluster-dns.md).

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| `proxy . /etc/resolv.conf` in the Corefile | Removed in CoreDNS 1.5. Use `forward . /etc/resolv.conf`. With `proxy`, CoreDNS **doesn't start** |
| `upstream` in the `kubernetes` block | Removed in 1.7, and also stops CoreDNS. Just delete the line |
| `/etc/hosts` entries written as `web 10.244.2.5` | The address comes first: `10.244.2.5 web` |
| `cat >> /etc/hosts` to show a file | `>>` appends. To read it: `cat /etc/hosts` |
| A DNS table with the Pod names `web`, `test`, `db` | Only to explain the idea. Pods get a name from their IP, not their own name ([11](11-cluster-dns.md#2-all-the-names)) |
| `host 10-244-2-5` fails, the full name works | Right: the search list only has `svc` endings, no `pod` ones |

---

## Exam angle

- **"Forward `example.corp` to 10.1.1.1" or "add a custom domain":** edit the ConfigMap `coredns` in `kube-system`, restart the Deployment, test from a Pod with `nslookup`.
- **"Make `*.svc.<other-domain>` work too":** add the domain to the `kubernetes` line.
- **"Which address do Pods use for DNS, and where is it set?":** the `kube-dns` Service, and `clusterDNS` in `/var/lib/kubelet/config.yaml`.
- **Back up the ConfigMap first.** A broken Corefile can take DNS down for the whole cluster.
- **Names to remember:** Deployment and ConfigMap are `coredns`, the Service is `kube-dns`, the label is `k8s-app=kube-dns`.
- **Trap:** editing `/etc/coredns/Corefile` inside the Pod. It's mounted from the ConfigMap.

## References

- [Customizing DNS Service](https://kubernetes.io/docs/tasks/administer-cluster/dns-custom-nameservers/) — "CoreDNS ConfigMap options" (the default Corefile) and a stub-domain example to copy
- [Debugging DNS Resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/) — turning on `log`, checking the Pods and Service
- [CoreDNS: kubernetes plugin](https://coredns.io/plugins/kubernetes/) and [hosts plugin](https://coredns.io/plugins/hosts/) — every option
