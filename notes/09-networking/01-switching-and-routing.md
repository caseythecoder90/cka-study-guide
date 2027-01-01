# 01 — Linux Networking Basics: Switching and Routing

A Kubernetes node is a Linux host that forwards packets between Pods, other nodes and the outside. The tools for looking at that are the ordinary ones: `ip link`, `ip addr` and `ip route`. This chapter covers them with plain hosts; Pods use exactly the same mechanisms.

---

## 1. Same network: switching

Hosts on the same network talk directly through a **switch**. Each host needs an **interface** (`eth0`) with an IP address in that network.

```bash
ip link                                    # interfaces, and whether they're UP
ip addr add 192.168.1.10/24 dev eth0       # give the interface an address
ip link set eth0 up                        # turn it on
ping 192.168.1.11
```

**`/24` is what defines "same network".** It means the first 24 bits (`192.168.1`) are the network and the rest is the host, so `192.168.1.0/24` covers `192.168.1.0` to `192.168.1.255`. A smaller number is a bigger network: Pod networks are often `/16` (`10.244.0.0/16`), split into one `/24` per node.

| Host has | Destination | Result |
|---|---|---|
| `192.168.1.10/24` | `192.168.1.11` | Same network: sent directly |
| `192.168.1.10/24` | `192.168.2.10` | Another network: needs a router |

### Reading the number after the slash

An IPv4 address is 32 bits, written as four numbers of 8 bits (0 to 255). The number after the slash says how many bits, from the left, are **fixed** as the network's name. The rest is free for hosts.

| Written | Fixed | Free | Range | Addresses |
|---|---|---|---|---|
| `10.0.0.0/8` | `10` | 3 numbers | `10.0.0.0` - `10.255.255.255` | 16,777,216 |
| `10.244.0.0/16` | `10.244` | 2 numbers | `10.244.0.0` - `10.244.255.255` | 65,536 |
| `10.244.1.0/24` | `10.244.1` | 1 number | `10.244.1.0` - `10.244.1.255` | 256 |
| `10.244.1.5/32` | everything | nothing | `10.244.1.5` | 1 |

**To check "is this address in that network?", compare only the fixed part.** `10.244.3.7` is in `10.244.0.0/16` (both start with `10.244`) but not in `10.244.1.0/24`.

**When it isn't 8, 16 or 24,** the split falls inside one of the numbers. Find the block size: 2 to the power of the free bits **in that number**. Networks start at multiples of it.

| Network | Split is in | Free bits there | Block | Range |
|---|---|---|---|---|
| `192.168.50.64/26` | 4th number | 32 - 26 = 6 | 64 | `.64` - `.127` (blocks start at 0, 64, 128, 192) |
| `10.96.0.0/12` | 2nd number | 16 - 12 = 4 | 16 | `10.96.0.0` - `10.111.255.255` |

Those two are worth knowing: `/26` is how Calico hands out Pod addresses, and `10.96.0.0/12` is kubeadm's default Service range.

In a normal network the first address names the network and the last is for broadcast, so a `/24` has 254 usable ones. `255.255.255.0` is the older way to write `/24`.

### The route to your own network

Giving an interface an address also creates a route to its own network, automatically:

```text
192.168.1.0/24 dev eth0 proto kernel scope link src 192.168.1.10
```

## 2. Another network: routes and gateways

A **router** has an interface in both networks and passes packets between them. If the network is a room, the **gateway** is the door: each host has to be told which door leads where. That's a **route**.

```bash
ip route                                       # the routing table
ip route add 192.168.2.0/24 via 192.168.1.1    # to reach that network, go through this gateway
ip route add default via 192.168.1.1           # for everything else (the internet)
ip route del 192.168.2.0/24
```

- **The gateway must be in the host's own network.** Host A (`192.168.1.10`) uses the router's near side, `192.168.1.1`, never `192.168.2.1`. Otherwise: `Nexthop has invalid gateway`.
- **`default`** is the same as `0.0.0.0/0`: used when nothing more specific matches.
- **The most specific route wins.** With a `default` and a `192.168.1.0/24` route, traffic to `192.168.1.10` uses the second, whatever the order. That's how one host can use one router for the internet and another for an internal network.

Ask the kernel instead of working it out:

```bash
ip route get 192.168.2.5
# 192.168.2.5 via 192.168.1.6 dev eth0 src 192.168.1.5
```

Reading a table:

| Line | Meaning |
|---|---|
| `192.168.1.0/24 dev eth0 ...` | Directly connected: no gateway |
| `192.168.2.0/24 via 192.168.1.1 dev eth0` | Through a gateway |
| `default via 192.168.1.1 dev eth0` | Everything else |

## 3. A Linux host as a router

A host with interfaces in two networks can be the router. **This is what every Kubernetes node does for its Pods.**

![Host A (192.168.1.5) has a route to 192.168.2.0/24 via 192.168.1.6. Its request crosses the switch of network 192.168.1.0/24 to host B, which has eth0 192.168.1.6 and eth1 192.168.2.6 and net.ipv4.ip_forward set to 1. B forwards it over the switch of network 192.168.2.0/24 to host C (192.168.2.5). The reply needs C's own route to 192.168.1.0/24 via 192.168.2.6](./diagrams/01-routing-through-a-host.svg)

A can reach C only when **three** things are in place:

| Missing | What `ping` shows on A |
|---|---|
| A's route to C's network | `Network is unreachable`, immediately |
| C's route **back** to A's network | Nothing: 100% packet loss |
| Forwarding on B | Nothing: 100% packet loss |

```bash
# on A                                               # on C
ip route add 192.168.2.0/24 via 192.168.1.6          ip route add 192.168.1.0/24 via 192.168.2.6
```

**IP forwarding** is off by default on Linux: a host drops packets that aren't for itself.

```bash
sysctl net.ipv4.ip_forward                 # same value as /proc/sys/net/ipv4/ip_forward
sysctl -w net.ipv4.ip_forward=1            # now, until the next reboot
```

To keep it, write it to a file. This is a node preparation step for kubeadm:

```bash
echo 'net.ipv4.ip_forward = 1' | sudo tee /etc/sysctl.d/k8s.conf
sudo sysctl --system                       # load all sysctl files
```

To see all four stages, run [`examples/networking/routing-lab.sh`](../../examples/networking/routing-lab.sh) on any Linux machine. It builds A, B and C in network namespaces and cleans up after itself.

## 4. Nothing here survives a reboot

`ip addr add`, `ip route add` and `sysctl -w` change the running system only.

| Setting | Permanent place |
|---|---|
| Addresses and routes | Netplan `/etc/netplan/*.yaml` (Ubuntu), NetworkManager (RHEL) |
| Kernel parameters | `/etc/sysctl.d/*.conf` |

On a cluster, the CNI plugin adds the Pod routes itself and puts them back after a reboot.

## 5. On a Kubernetes node

```bash
ip -br addr                    # one line per interface: name, state, address
ip route                       # node network, default gateway, Pod networks
ip route | grep default        # "what is the default gateway of this node?"
ip link show eth0              # state and MAC address
```

Typical extra entries on a node with Flannel:

```text
default via 172.16.0.1 dev eth0
10.244.0.0/24 dev cni0 proto kernel scope link src 10.244.0.1       # Pods on this node
10.244.1.0/24 via 10.244.1.0 dev flannel.1 onlink                   # Pods on node01
```

**Troubleshooting order**, for any "A can't reach B":

1. `ip -br addr`: is the interface `UP`, with the right address and prefix?
2. `ip route get <B>`: is there a route, through the right gateway and interface?
3. `ping <gateway>`: does the first hop answer?
4. `sysctl net.ipv4.ip_forward` on every host in between
5. The route **back**, on B
6. Then firewalls: `iptables -L -n`, cloud security groups

`Network is unreachable` points at step 2 on your own host. Silence points at steps 4 to 6.

## 6. Corrections to the slides

| Slide | Correct |
|---|---|
| `route` | Works, but it's the old net-tools command and often isn't installed. Use `ip route` |
| `default` shown with genmask `255.255.255.0` | A default route's mask is `0.0.0.0`: it matches everything |
| Routing table empty, although `eth0` has an address | The route to its own network (`192.168.1.0/24 dev eth0`) is there as soon as the interface is up |
| `ip addr add` followed directly by `ping` | The interface must also be `UP`: `ip link set eth0 up` |
| `echo 1 > /proc/sys/net/ipv4/ip_forward` prints `1` | It prints nothing. Read the file to check |
| `/etc/sysctl.conf` | Prefer your own file in `/etc/sysctl.d/`, as the Kubernetes docs do, then `sysctl --system` |

---

## Exam angle

- **Lookup questions about a node:** which interface has the node's IP (`ip -br addr`, compared with `k get nodes -o wide`), its MAC address (`ip link show eth0`), its default gateway (`ip route`).
- **Node preparation:** "configure the system for Kubernetes" includes `net.ipv4.ip_forward = 1` in `/etc/sysctl.d/`, then `sysctl --system`. Setting it only with `sysctl -w` loses it at reboot.
- **Run these on the node** named in the task: `ssh` first, `exit` afterwards.
- **Trap:** changing or deleting a node's routes by hand while debugging. Look, don't edit: the CNI plugin owns them.

## References

- [Container Runtimes](https://kubernetes.io/docs/setup/production-environment/container-runtimes/) — "Enable IPv4 packet forwarding": the exact sysctl commands to copy
- [Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/) — how Pod, Service and node networks fit together
