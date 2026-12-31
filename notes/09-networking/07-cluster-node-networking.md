# 07 — Networking Between Cluster Nodes

Before Pods can talk to each other, the **nodes** must. This chapter is about the machines themselves: what each one needs, which ports have to be open, and how to check. Pod networking builds on top of it in the next chapter.

---

## 1. What every node needs

| Requirement | Check on the node |
|---|---|
| An interface with an address the other nodes can reach | `ip -br addr`, then `ping <other node>` |
| A unique hostname | `hostname` |
| A unique MAC address | `ip link show eth0` |
| A unique `product_uuid` | `sudo cat /sys/class/dmi/id/product_uuid` |
| The ports below reachable | `nc -zv -w 2 <node> <port>` |

MAC address and `product_uuid` are unique on real hardware. **Cloned virtual machines** are where they turn out identical, and then joining the cluster can fail.

## 2. The ports

![kubectl, kubelets, kube-proxy and Pods connect to the kube-apiserver on port 6443 on the control plane node. The kube-apiserver connects to etcd, which uses 2379 for clients and 2380 for other etcd members, and to the kubelet on port 10250 of every node for logs and exec. kube-scheduler (10259) and kube-controller-manager (10257) are only reached from their own node. Users and load balancers connect to NodePort Services on ports 30000 to 32767 of every node](./diagrams/08-cluster-ports.svg)

**Control plane nodes**

| Port | Component | Who connects |
|---|---|---|
| **6443** | kube-apiserver | **Everyone**: kubectl, all kubelets, kube-proxy, scheduler, controller manager, Pods |
| **2379** | etcd, clients | kube-apiserver |
| **2380** | etcd, between members | Other etcd members. Only matters with more than one control plane node |
| **10250** | kubelet | kube-apiserver, metrics-server |
| 10259 | kube-scheduler | Its own node only (health, metrics) |
| 10257 | kube-controller-manager | Its own node only |

**Worker nodes**

| Port | Component | Who connects |
|---|---|---|
| **10250** | kubelet | kube-apiserver (`kubectl logs`, `exec`), metrics-server |
| 10256 | kube-proxy health | Load balancers checking the node |
| **30000-32767**, TCP and UDP | NodePort Services | Users, load balancers |

**Plus the CNI plugin's own port, between all nodes.** It's not in the Kubernetes tables and often forgotten:

| Plugin | Port |
|---|---|
| Flannel | UDP 8472 (VXLAN) |
| Calico | UDP 4789 (VXLAN) or TCP 179 (BGP), depending on its mode |

**Remember the direction.** Components connect **to** the API server on 6443; the scheduler and controller manager don't receive work on their ports. The API server opens connections itself only to etcd, to kubelets, and to webhooks and extension API servers.

In the exam, search the docs for "ports and protocols": both tables are on one page.

## 3. Check what's listening

```bash
sudo ss -tlnp                        # TCP ports this node listens on, and the program
sudo ss -tlnp | grep kube-scheduler
sudo ss -tnp | grep '"etcd"' | grep -c ':2379 '     # etcd's open client connections
```

| `ss` option | Meaning |
|---|---|
| `-t` / `-u` | TCP / UDP |
| `-l` | Only listening ports. Leave it out to see open connections |
| `-n` | Numbers, not service names |
| `-p` | The program; needs `sudo` |

`netstat -plnt` shows the same, where it's still installed.

**The address in front of the port says who may connect:**

| Local address | Reachable from |
|---|---|
| `127.0.0.1:10259` | This node only. kubeadm sets up the scheduler and controller manager like this |
| `10.0.1.10:2379` | Whoever can reach that address |
| `*:6443` or `0.0.0.0:6443` | Every interface, including a public one |

## 4. Check a port from another node

```bash
nc -zv -w 2 10.0.1.10 6443
```

| Answer | Meaning |
|---|---|
| `succeeded!` | Open, and something is listening |
| `Connection refused` | The machine answered, but nothing listens on that address and port. **Look at the component** |
| `timed out` | No answer at all. **Look at the firewall**, or the machine is down |

## 5. Nodes with two network cards

Cloud servers often have a public and a private interface. Cluster traffic should use the private one.

| Setting | Decides |
|---|---|
| `kubeadm init --apiserver-advertise-address=<private IP>` | The address the control plane announces |
| kubelet `--node-ip=<private IP>` | The node's INTERNAL-IP |

```bash
k get nodes -o wide                  # INTERNAL-IP: is it the one you expect?
ip route get <INTERNAL-IP of another node>
```

Left alone, both pick the interface with the default route, usually the public one.

**Open to the internet, at most:** the ports your users need (80, 443), and 6443 and 22 from your own address only. Never etcd or the kubelet: whoever can use etcd controls the whole cluster.

## 6. Installing a network add-on

`kubeadm init` leaves the nodes `NotReady` until a CNI plugin is installed ([06](06-container-network-interface.md)). The Kubernetes docs list the plugins but not the commands to install them; in the exam, the task gives you the manifest.

```bash
k apply -f <manifest from the task>
k get pods -A -w                     # the plugin's Pods: one per node, Running
k get nodes                          # Ready
```

- **Check the Pod range first.** The one in the manifest must match the cluster's: `k cluster-info dump | grep -m1 cluster-cidr`.
- If `apply` fails with `metadata.annotations: Too long`, use `k create -f`, or `k apply --server-side -f`.
- If the task needs NetworkPolicies, choose one that enforces them: Calico, not Flannel.

## 7. Troubleshooting

| Symptom | Port to check |
|---|---|
| `kubeadm join` hangs, kubelet logs `connection refused` or a timeout to `:6443` | 6443, from the worker to the control plane |
| `kubectl get` works but `kubectl logs` and `exec` fail with a timeout to `:10250` | 10250, from the control plane to that node |
| `kubectl top` shows nothing for one node | 10250, from the metrics-server Pod |
| Pods on one node work, but can't reach Pods on another | The CNI plugin's port, between the nodes |
| A NodePort works from inside but not from outside | 30000-32767 in the firewall |
| Second control plane node won't join | 2379 and 2380 between control plane nodes |

## 8. Corrections to the slides

| Slide | Correct |
|---|---|
| etcd peer port `23780` | **2380** |
| etcd 2379-2380 as one entry | 2379 is for clients (the API server), 2380 for traffic between etcd members |
| Worker ports: only 10250 and NodePorts | Also 10256 (kube-proxy health) and the CNI plugin's port. NodePorts can be UDP too |
| `arp`, `route`, `netstat` | `ip neigh`, `ip route`, `ss` |
| Weave Net in the labs | The original project is archived. Use Flannel, Calico or Cilium |

---

## Exam angle

- **Lookup questions:** "which port does the scheduler listen on?" → `sudo ss -tlnp | grep scheduler`. "How many client connections does etcd have?" → the last command in section 3. "Which interface connects the nodes?" → INTERNAL-IP from `k get nodes -o wide`, then find it in `ip -br addr`.
- **`refused` or `timed out`** decides where to look: the component, or the network.
- **Control plane down?** `kubectl` failing with `connection refused` on 6443 means the API server isn't running: `crictl ps -a`, then its manifest.
- **Trap:** testing 10257 or 10259 from another node. They listen on `127.0.0.1`, so `refused` is correct there.

## References

- [Ports and Protocols](https://kubernetes.io/docs/reference/networking/ports-and-protocols/) — both port tables
- [Installing kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/install-kubeadm/) — "Verify the MAC address and product_uuid", "Check required ports"
- [Installing Addons](https://kubernetes.io/docs/concepts/cluster-administration/addons/) — the list of network plugins
