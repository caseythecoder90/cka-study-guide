# 08 — Pod Networking

The nodes can reach each other ([07](07-cluster-node-networking.md)). Now Pods have to. This chapter puts the earlier pieces together: namespaces and bridges ([04](04-network-namespaces.md)), routes ([01](01-switching-and-routing.md)) and CNI ([06](06-container-network-interface.md)).

---

## 1. The rules

Kubernetes doesn't build the Pod network. It only says what it must do:

1. Every Pod has its **own address**, unique in the cluster.
2. Every Pod can reach every Pod **on the same node** by that address.
3. Every Pod can reach every Pod **on other nodes** by that address, **without NAT**.

"Without NAT" means the receiver sees the sender's real Pod address. A CNI plugin has to make this true.

## 2. How it's done

**Give each node its own slice** of the Pod network, so no address is used twice and the address itself tells you the node:

| Node | Node address | Its Pods |
|---|---|---|
| node1 | `192.168.1.11` | `10.244.1.0/24` |
| node2 | `192.168.1.12` | `10.244.2.0/24` |
| node3 | `192.168.1.13` | `10.244.3.0/24` |

All three are parts of the cluster's Pod range, `10.244.0.0/16`.

| When | What | Who does it on a real cluster |
|---|---|---|
| Once per node | Create a bridge with the first address of the slice (`10.244.1.1`) | CNI plugin |
| Once per Pod | Cable to the bridge, an address, a default route to the bridge | CNI plugin, `ADD` |
| Once per pair of nodes | "That node's Pods are behind that node": `ip route add 10.244.2.0/24 via 192.168.1.12` | The CNI solution's DaemonSet |

**Follow one packet** from pod-a on node 1 to pod-c on node 2:

![pod-a (10.244.1.2) on node 1 (192.168.1.11) sends to pod-c (10.244.2.2). Step 1: pod-a's default route leads to the bridge cni0, 10.244.1.1. Step 2: node 1 looks in its routes and finds 10.244.2.0/24 via 192.168.1.12. Step 3: the packet crosses the node network to node 2. Step 4: node 2's route says 10.244.2.0/24 is on its own cni0, 10.244.2.1. Step 5: the bridge delivers it to pod-c](./diagrams/09-pod-to-pod.svg)

1. pod-a has one route out: its default gateway, the bridge.
2. Node 1 looks up `10.244.2.2`: that's in `10.244.2.0/24`, **via node 2**.
3. The packet crosses the normal network between the nodes.
4. Node 2 looks it up: `10.244.2.0/24` is its **own** bridge.
5. The bridge delivers it. The reply takes the same way back.

**Each node is a router for its Pods.** That's why `net.ipv4.ip_forward` must be 1.

## 3. See it work

[`examples/networking/pod-network-lab.sh`](../../examples/networking/pod-network-lab.sh) builds these three nodes and four Pods on one Linux machine:

```text
== 1. Bridges and Pods exist. The nodes know nothing about each other's Pods
   pod-a  -> 10.244.1.3  1 received
   pod-a  -> 10.244.2.2  Destination Net Unreachable

== 2. Each node gets one route per other node
   pod-a  -> 10.244.2.2  1 received

== 4. No NAT: pod-c sees pod-a's own address
   request in pod-c's log came from: 10.244.1.2
```

Steps 1 and 2 are the point: Pods on one node work as soon as there's a bridge. Across nodes, **the only thing missing is routes**.

## 4. What real CNI plugins add

Plain routes need nodes that reach each other directly, on a network that accepts Pod addresses. Many networks, clouds included, drop packets with addresses they don't know. So there are two ways:

| | **Routes** | **Overlay (VXLAN)** |
|---|---|---|
| How | As above: Pod packets travel as they are | The node puts the Pod packet **inside** a packet addressed to the other node, which unpacks it |
| The network between sees | Pod addresses | Only node addresses |
| Needs | A cooperating network, or BGP to tell it the routes | One UDP port open between the nodes ([07](07-cluster-node-networking.md#2-the-ports)) |
| In the node's routes | `10.244.2.0/24 via 192.168.1.12 dev eth0` | `10.244.2.0/24 ... dev flannel.1`, or `dev vxlan.calico` |
| Used by | Calico with BGP, Flannel `host-gw`, cloud CNIs | Flannel's default, Calico in VXLAN mode, Cilium's default |

An overlay is an envelope: the letter inside is unchanged, so rule 3 still holds.

**Calico has no bridge.** Each Pod gets its own route on the node, `192.168.50.65 dev cali1a2b3c...`, and each node gets blocks of 64 addresses (`/26`) instead of one `/24`. The idea is the same.

## 5. Look at it on a cluster

```bash
k get pods -A -o wide                                       # Pod addresses and their nodes
k get nodes -o custom-columns=NODE:.metadata.name,IP:.status.addresses[0].address,PODS:.spec.podCIDR
ip route                                                    # on a node: its own Pods, and the other nodes' slices
ip route get <pod IP>                                       # which way a packet to that Pod goes
k exec <pod> -- cat /proc/net/route                         # the Pod's routes, if it has no ip command
```

| Find out | Look at |
|---|---|
| The cluster's Pod range | `--cluster-cidr` in `/etc/kubernetes/manifests/kube-controller-manager.yaml` |
| A node's slice | `.spec.podCIDR` of the node. **Calico ignores it** and uses its own pool: `k get ippools.crd.projectcalico.org -o yaml` |

The Pod range comes from `kubeadm init --pod-network-cidr`. It must not overlap the node network or the Service range (`10.96.0.0/12`).

## 6. Troubleshooting

Find out how far it works, then look at that part:

| Test | If it fails |
|---|---|
| Does the Pod have an address? `k get pod -o wide` | CNI plugin: [06](06-container-network-interface.md#5-troubleshooting) |
| Pod to a Pod on the **same** node | The bridge or cables on that node, or a NetworkPolicy |
| Pod to a Pod on **another** node | Routes on both nodes (`ip route`), the plugin's port between nodes, `ip_forward` |
| Pod to a Service | kube-proxy and endpoints, not the Pod network |
| Pod to a name | CoreDNS |

```bash
k run t --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- -T 3 http://<pod IP>:<port>
```

Test with the Pod **IP** first. It leaves out Services and DNS, so you know which layer is broken.

## 7. Corrections to the slides

| Slide | Correct |
|---|---|
| The same addresses (`172.18.1.11` to `.14`) on all three nodes | Breaks rule 1: an address may exist only once in the cluster. The later slides have it right |
| One route per Pod: `ip route add 10.244.2.2 via 192.168.1.12` | Works for one Pod. Use the node's whole slice: `10.244.2.0/24 via 192.168.1.12` |
| `ping 10.244.2.2` answered by `8.8.8.8` | Copied from another slide: the reply comes from `10.244.2.2` |
| `iptables ... -s 192.168.15.0/24 -j MASQUERADE` | Would also hide Pod addresses between Pods and break rule 3. Real plugins exclude the Pod range |
| `--cni-bin-dir=/etc/cni/bin` | `/opt/cni/bin`. These are no longer kubelet flags; containerd has them in its configuration |
| `./net-script.sh add <container> <namespace>` | A simplification: see the real call in [06](06-container-network-interface.md#2-what-a-call-looks-like) |

---

## Exam angle

- **You won't build a Pod network.** You read one: "what is the Pod range?", "which node does this Pod IP belong to?", "what is a Pod's default gateway?" (`k exec <pod> -- ip route`).
- **Pods on one node work, across nodes they don't:** CNI plugin Pods first (`k get pods -A -o wide`), then its port between the nodes.
- **Always test by Pod IP, then Service IP, then name.** The first one that fails is your layer.
- **Trap:** a `--pod-network-cidr` that differs from the range in the CNI manifest.

## References

- [Services, Load Balancing, and Networking](https://kubernetes.io/docs/concepts/services-networking/) — "The Kubernetes network model": the rules above
- [Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/) — the Pod, Service and node address ranges
