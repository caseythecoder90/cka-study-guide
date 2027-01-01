# 06 — Container Network Interface (CNI)

**What CNI is:** a standard way for a container runtime to ask a program "connect this container to the network" and, later, "disconnect it".

**What it's for:** every container needs the same setup: a cable into its namespace, an address, routes, NAT ([04](04-network-namespaces.md)). Without a standard, each runtime would write that itself, and each network vendor would need a version for each runtime. With CNI, any runtime works with any network plugin.

| Word | Means |
|---|---|
| **CNI** | The specification: how the program is called, and what it answers |
| **CNI plugin** | The program that does the work: `bridge`, `flannel`, `calico`, ... |
| **CNI configuration** | A JSON file that says which plugin to use, with which settings |

It's the network counterpart of CRI (runtimes) and CSI (storage): [08-02](../08-storage/02-container-storage-interface.md).

---

## 1. Who does what

![The kubelet sees that a Pod was scheduled to its node and asks the container runtime, containerd, over CRI to start it. The runtime creates the Pod's network namespace and reads the configuration in /etc/cni/net.d/. Over CNI it runs the plugin, a program in /opt/cni/bin/, with the command ADD. The plugin creates the veth pair, address, routes and NAT and returns the address as JSON. The Pod now has an address such as 10.244.1.5](./diagrams/07-cni-call.svg)

| Step | Done by |
|---|---|
| Create the network namespace | **Container runtime** |
| Bridge, cable, attach both ends, address, bring up, NAT | **CNI plugin** |
| Remove it all when the Pod goes | CNI plugin, called with `DEL` |

The **kubelet doesn't call CNI**, and neither does the API server. Networking for a Pod happens entirely on its node.

## 2. What a call looks like

A plugin is an ordinary program. The runtime starts it with parameters in environment variables and the configuration on standard input:

```bash
CNI_COMMAND=ADD  CNI_CONTAINERID=pod1  CNI_NETNS=/var/run/netns/pod1  CNI_IFNAME=eth0 \
CNI_PATH=/opt/cni/bin  /opt/cni/bin/bridge < network.conf
```

| Variable | Says |
|---|---|
| `CNI_COMMAND` | What to do: `ADD`, `DEL`, `CHECK` |
| `CNI_NETNS` | In which namespace |
| `CNI_IFNAME` | What to call the interface inside |

The answer is JSON with the address it assigned:

```json
{ "ips": [ { "address": "10.244.9.2/24", "gateway": "10.244.9.1" } ] }
```

**See it happen:** [`examples/networking/cni-lab.sh`](../../examples/networking/cni-lab.sh) plays the runtime. It calls the real `bridge` plugin for two empty namespaces; one command later they have an address and a default route and can ping each other. You never type this on a cluster, but it shows there's nothing more to it.

## 3. Kinds of plugins

| Kind | Examples | Job |
|---|---|---|
| **Interface** | `bridge`, `macvlan`, `ipvlan`, `vlan` | Create the interface and connect it |
| **IPAM** (IP address management) | `host-local`, `dhcp`, `static` | Only pick an address; called by the interface plugin. `host-local` keeps one file per used address in `/var/lib/cni/networks/` |
| **Extras** | `portmap`, `bandwidth` | Run after the first one; `portmap` provides `hostPort` |
| **Complete network solutions** | Calico, Cilium, Flannel, Antrea | Connect Pods **across nodes**, usually with a DaemonSet that keeps the routes up to date |

The first three come from the CNI project itself. The basic `bridge` plugin only covers one node; that's why a cluster needs one from the last row.

**Kubernetes comes without one.** After `kubeadm init` you install a solution yourself, and it must meet three rules:

1. Every Pod has its own address, unique in the cluster.
2. Every Pod can reach every other Pod, on any node, **without NAT**.
3. Programs on a node (the kubelet) can reach the Pods on that node.

Choosing one: Calico and Cilium also enforce NetworkPolicies; Flannel doesn't ([07-17](../07-security/17-network-policies.md)).

## 4. On a node

| Path | Holds |
|---|---|
| `/etc/cni/net.d/` | Configuration, e.g. `10-flannel.conflist` |
| `/opt/cni/bin/` | The plugin programs |

Both are containerd's defaults, set in `/etc/containerd/config.toml`.

```bash
ls /etc/cni/net.d/                                     # which solution is configured
cat /etc/cni/net.d/*.conflist                          # "type" = the program in /opt/cni/bin
ls /opt/cni/bin/
```

```json
{
  "name": "cbr0",
  "cniVersion": "1.0.0",
  "plugins": [
    { "type": "flannel", "delegate": { "isDefaultGateway": true } },
    { "type": "portmap", "capabilities": { "portMappings": true } }
  ]
}
```

`"type": "flannel"` means: run `/opt/cni/bin/flannel`. The plugins in the list run in order.

**With several files, the first by name is used.** `05-cilium.conflist` beats `10-flannel.conflist`. A leftover file from an old plugin can therefore win.

**Programs in `/opt/cni/bin/` prove nothing.** The basic set (`bridge`, `flannel`, `host-local`, ...) is installed with the container runtime, so `flannel` is often there on a Calico cluster. Only the configuration says what's used.

### Reading a configuration

A `.conflist` file has a `plugins` list, run in order. A `.conf` file describes a single plugin, with no list. containerd reads both, and `.json`; other files there, such as `calico-kubeconfig`, aren't configurations.

**A simple one,** `10-bridge.conf`:

```json
{
  "cniVersion": "1.0.0",
  "name": "mynet",
  "type": "bridge",
  "bridge": "cni0",
  "isGateway": true,
  "ipMasq": true,
  "ipam": {
    "type": "host-local",
    "subnet": "10.22.0.0/16",
    "routes": [ { "dst": "0.0.0.0/0" } ]
  }
}
```

| Setting | What the plugin does with it |
|---|---|
| `type` | The program to run: `/opt/cni/bin/bridge` |
| `bridge` | Name of the bridge it creates on the node |
| `isGateway` | Gives the bridge an address (`10.22.0.1`), so it can be the Pods' gateway |
| `ipMasq` | NAT for Pod traffic that leaves the Pod range |
| `ipam.type` | The second program, which picks addresses: `/opt/cni/bin/host-local` |
| `ipam.subnet` | The range it picks from |
| `ipam.routes` | Routes inside the Pod. `0.0.0.0/0` = default route |

Everything from [04](04-network-namespaces.md) is there, as settings instead of commands.

**A real one,** Calico's `10-calico.conflist`, shortened:

```json
{
  "name": "k8s-pod-network",
  "cniVersion": "0.3.1",
  "plugins": [
    {
      "type": "calico",
      "ipam": { "type": "calico-ipam", "assign_ipv4": "true" },
      "policy": { "type": "k8s" },
      "kubernetes": { "kubeconfig": "/etc/cni/net.d/calico-kubeconfig" },
      "log_file_path": "/var/log/calico/cni/cni.log"
    },
    { "type": "portmap", "snat": true, "capabilities": { "portMappings": true } }
  ]
}
```

| Setting | Meaning |
|---|---|
| `calico`, then `portmap` | Two programs for each Pod: the network, then `hostPort` support |
| `calico-ipam` | Calico picks addresses itself, from its IP pool. That's why **there's no subnet in this file**: `k get ippools.crd.projectcalico.org -o yaml` |
| `policy: k8s` | Enforces NetworkPolicies |
| `kubeconfig` | The plugin talks to the API server with this file, for example to read the Pod's labels |
| `log_file_path` | On the node. Look here when Pods hang in `ContainerCreating` |

There's no `bridge` setting because Calico doesn't use one.

Don't edit these files on a node that runs a complete solution: its DaemonSet writes them, and your change is overwritten.

## 5. Troubleshooting

Order: node status → CNI Pods → files on the node → runtime logs.

```bash
k get nodes ; k describe node <node> | grep -A8 Conditions
k get pods -A -o wide | grep -Ei 'calico|cilium|flannel'      # one per node, Running?
ls /etc/cni/net.d/ /opt/cni/bin/                              # on the node
journalctl -u containerd --since '10 min ago' | grep -i cni
```

| Symptom | Cause |
|---|---|
| Nodes `NotReady` with `cni plugin not initialized`, CoreDNS `Pending`, right after `kubeadm init` | No CNI installed yet: expected. Install one |
| One node `NotReady` with the same message | The CNI's DaemonSet Pod isn't running there, or `/etc/cni/net.d/` is empty |
| Pod stuck in `ContainerCreating`, event `FailedCreatePodSandBox ... failed to find plugin "x" in path [/opt/cni/bin]` | The program named in `type` is missing |
| Pods on one node reach each other, but not Pods on other nodes | The solution's Pods or the traffic between nodes: check its logs and firewalls |
| Pods get addresses from an unexpected range | Another file in `/etc/cni/net.d/` sorts first |

Control-plane Pods run even without a CNI plugin, because they use the host network.

## 6. Corrections to the slides

| Slide | Correct |
|---|---|
| `bridge add <cid> <namespace>` | A simplified picture. The real call uses `CNI_COMMAND=ADD` and the other variables, plus the configuration on standard input. (`bridge` in a shell is a different tool, from iproute2) |
| Kubernetes creates the namespace and calls the plugin | The **container runtime** does. The kubelet's CNI flags were removed in 1.24 |
| Kubernetes creates Docker containers with `--network=none`, then calls the plugin | How it worked with dockershim. containerd and CRI-O call CNI themselves |
| `ls` shows `10-bridge.conflist`, then `cat 10-bridge.conf` | Two different formats. The content shown, with `type` at the top level, belongs in a `.conf`; a `.conflist` needs a `plugins` list |
| rkt as a current runtime | The project has ended. On Kubernetes nodes, CNI is called by containerd or CRI-O |

**Docker doesn't use CNI:** it has its own model, CNM (Container Network Model). That's why `docker run --network=cni-bridge` fails.

---

## Exam angle

- **"Which CNI plugin does this cluster use?":** `ls /etc/cni/net.d/` on a node, or the Pods in `kube-system` and `kube-flannel`, `calico-system`, `cilium`.
- **"Which Pod range does the plugin use?":** `ipam.subnet` in the configuration. If it isn't there, the solution keeps it elsewhere: Calico in its IP pool, Flannel in the ConfigMap `kube-flannel-cfg`.
- **"Which program sets up Pod networking on this node?":** the `type` in that file; the program is in `/opt/cni/bin/`.
- **"Install a CNI plugin":** apply the given manifest, wait for its Pods, then check that nodes turn `Ready`. If NetworkPolicies are required, Flannel is the wrong choice.
- **Pod network range:** what you gave `kubeadm init --pod-network-cidr` must match the plugin's configuration. Flannel expects `10.244.0.0/16` by default.
- **Trap:** restarting the kubelet for a missing CNI configuration. Fix the CNI's DaemonSet first; the node turns `Ready` by itself.

## References

- [Network Plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/) — CNI in Kubernetes, `hostPort` support
- [Services, Load Balancing, and Networking](https://kubernetes.io/docs/concepts/services-networking/) — "The Kubernetes network model"
- [Installing Addons](https://kubernetes.io/docs/concepts/cluster-administration/addons/) — list of network plugins with links to their manifests
- [CNI specification](https://github.com/containernetworking/cni/blob/main/SPEC.md) and [reference plugins](https://www.cni.dev/plugins/current/) — every variable and setting
