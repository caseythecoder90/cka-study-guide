# 09 — IPAM: Who Gives a Pod Its Address

**IPAM** (IP address management) answers one question for each new Pod: which address is free? Kubernetes leaves that to the CNI plugin, and the plugin usually hands it to a second, small program: the **IPAM plugin**.

Two things have to be true, or the Pod network breaks:

- No address is used twice **on a node**.
- No address is used twice **in the cluster**.

---

## 1. Unique on a node: host-local

The `ipam` part of the CNI configuration ([06](06-container-network-interface.md#reading-a-configuration)) names the program and the range:

```json
"ipam": { "type": "host-local", "subnet": "10.244.1.0/24", "routes": [ { "dst": "0.0.0.0/0" } ] }
```

`host-local` keeps its list on the node, **one file per used address**:

```bash
ls /var/lib/cni/networks/<network name>/       # cbr0 for Flannel
```

```text
10.244.1.2  10.244.1.3  last_reserved_ip.0  lock
```

- The first address of the range (`10.244.1.1`) is kept for the bridge.
- Each file holds the ID of the Pod sandbox that owns the address.
- When the Pod goes, the plugin is called with `DEL` and the file is removed.
- New Pods get the **next** address, not the one just freed. A restarted Deployment therefore has new addresses: use a Service, never a Pod IP.

| IPAM plugin | Where addresses come from |
|---|---|
| `host-local` | A range per node, tracked in files. Used by Flannel and the basic `bridge` |
| `dhcp` | The DHCP server of the existing network |
| `calico-ipam` | Blocks from Calico's IP pool, tracked in the cluster |
| Cilium | Its agent on each node |

## 2. Unique in the cluster: a range per node

`host-local` knows only its own node. Two nodes with the **same** range both start at the first address and give it out twice. So each node needs its own range, and someone has to divide them up:

| | Flannel and most simple setups | Calico |
|---|---|---|
| Who divides | **kube-controller-manager** | Calico |
| From | `--cluster-cidr`, e.g. `10.244.0.0/16` | Its IP pool |
| Each node gets | One `/24` (`--node-cidr-mask-size`, default 24), in the node's `.spec.podCIDR` | `/26` blocks of 64. **Another block when one is full** |
| Result | At most 256 nodes in a `/16` | No fixed limit per node |

A `/24` has room for about 250 Pods. The kubelet stops at **110 Pods per node** by default, so the Pod limit normally comes first.

## 3. Look it up

```bash
grep -E 'cluster-cidr|node-cidr' /etc/kubernetes/manifests/kube-controller-manager.yaml   # the whole range
k get nodes -o custom-columns=NODE:.metadata.name,PODS:.spec.podCIDR                      # one range per node
k get pods -A -o wide --field-selector spec.nodeName=<node>                               # addresses in use
```

With Calico:

```bash
k get ippools.crd.projectcalico.org -o yaml | grep -E 'cidr|blockSize'
k get blockaffinities.crd.projectcalico.org                       # which node owns which block
```

**"What's the default gateway of Pods on this node?"** It's the first address of the node's range: `k exec <pod> -- ip route`, or the address of `cni0` in `ip -br addr`. Calico is different: every Pod gets `169.254.1.1`, a placeholder that the node answers for.

## 4. Troubleshooting

| Symptom | Cause |
|---|---|
| `ContainerCreating`, event `no IP addresses available in range set` | The node's range is used up, or files of Pods that no longer exist were left in `/var/lib/cni/networks/`. Compare the files with the Pods on that node |
| Two Pods with the same address, connections that fail at random | Two nodes with the same range |
| New node `NotReady`, event `CIDRNotAvailable` | The cluster range has no slice left for it |
| Flannel Pod crashes: `node "x" pod cidr not assigned` | The cluster was created without `--pod-network-cidr` |
| Pods can't reach some address in your own network | The Pod range overlaps it. Changing the range of a running cluster is a big job: choose it well at the start |

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| `host-local` with `"subnet": "10.244.0.0/16"`, used on all three nodes | Gives the first Pod on **every** node `10.244.0.2`. Each node needs its own range, as in the drawing beside it: `10.244.1.0/24`, `10.244.2.0/24`, ... |
| The CNI plugin keeps an `ip-list.txt` with free and assigned addresses | The idea is right. `host-local` stores only the used ones, one file each |
| Lists repeat `10.244.1.4` | A typo for `.4`, `.5`, `.6` |

---

## Exam angle

- **"What IP range do Pods on node01 get?":** `.spec.podCIDR`, or `ipam.subnet` in the CNI configuration, or Calico's blocks.
- **"What's the Pod range of the cluster?":** `--cluster-cidr`. Don't confuse it with the Service range, `--service-cluster-ip-range` on the API server.
- **New cluster with Flannel:** `kubeadm init --pod-network-cidr=10.244.0.0/16`, or its Pods crash.
- **Trap:** reading `.spec.podCIDR` on a Calico cluster. It may be filled in, but Calico doesn't use it.

## References

- [Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/) — "Kubernetes IP address ranges": who assigns Pod, Service and node addresses
- [kube-controller-manager](https://kubernetes.io/docs/reference/command-line-tools-reference/kube-controller-manager/) — `--cluster-cidr`, `--allocate-node-cidrs`, `--node-cidr-mask-size`
- [CNI host-local plugin](https://www.cni.dev/plugins/current/ipam/host-local/) — its settings and files
