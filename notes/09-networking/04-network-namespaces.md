# 04 — Network Namespaces, Bridges and NAT

Every Pod has its own IP address, its own ports and its own routing table, although many Pods share one node. Linux does that with **network namespaces**. This chapter builds by hand what a CNI plugin does for each Pod.

A **network namespace** is a separate copy of the network: interfaces, addresses, routes, firewall rules and ports. If the host is a house, a namespace is a closed room: whoever is inside sees only that room. The host can look into every room. (It has nothing to do with Kubernetes namespaces.)

The whole picture first. Each step below adds one piece:

![A Linux host contains namespace red (interface veth-red, 192.168.15.1/24) and namespace blue (interface veth-blue, 192.168.15.2/24). A virtual cable runs from each to the bridge v-net-0, a virtual switch, where the cable ends are called veth-red-br and veth-blue-br. The host's own address on the bridge is 192.168.15.5. The host routes between the bridge and eth0, its real network card with 192.168.1.2, which leads to other machines and the internet](./diagrams/04-namespaces-and-bridge.svg)

| Physical world | Linux | Command |
|---|---|---|
| A computer | Network namespace | `ip netns add` |
| A cable | **veth pair**: two interfaces; what goes in one end comes out of the other | `ip link add ... type veth peer name ...` |
| A switch | **Bridge** | `ip link add ... type bridge` |
| A router doing NAT | The host, with forwarding and `iptables` | `iptables -t nat` |

To follow along without changing your machine, run [`examples/networking/namespaces-lab.sh`](../../examples/networking/namespaces-lab.sh): it does all of this and shows which ping works after each step.

---

## 1. Create two namespaces

```bash
ip netns add red                    # create a namespace called red
ip netns add blue
ip netns                            # list them

ip netns exec red ip link           # run a command INSIDE red
ip -n red link                      # the same, shorter; only for ip commands
```

A new namespace has nothing but a loopback interface, switched off. No `eth0`, no routes: it can't reach anything.

## 2. Connect them directly with a cable

```bash
ip link add veth-red type veth peer name veth-blue   # make a cable; both ends are on the host for now
ip link set veth-red netns red                       # move this end into red
ip link set veth-blue netns blue                     # move the other end into blue

ip -n red addr add 192.168.15.1/24 dev veth-red      # give red's end an address
ip -n blue addr add 192.168.15.2/24 dev veth-blue
ip -n red link set veth-red up                       # switch both ends on
ip -n blue link set veth-blue up

ip netns exec red ping 192.168.15.2
```

**`ip link set X ...` means "change a property of interface X".** What changes depends on the next word:

| Command | Property it changes |
|---|---|
| `ip link set veth-red netns red` | **Which namespace** the interface is in. It disappears from the host's `ip link` and appears in red's |
| `ip link set veth-red up` | **On or off** |
| `ip link set veth-red-br master v-net-0` | **Which bridge** it's plugged into |

A cable connects exactly two. For three or more namespaces you need a switch.

## 3. Connect many with a bridge

A **bridge** is a switch made of software. The host sees it as one more interface; the namespaces see it as the switch they're plugged into. Instead of red to blue, each namespace gets its own cable **to the bridge**.

```bash
ip -n red link del veth-red                          # remove the direct cable; the other end goes with it

ip link add v-net-0 type bridge                      # create the switch
ip link set v-net-0 up                               # switch it on

# red: one cable, one end in the namespace, the other in the switch
ip link add veth-red type veth peer name veth-red-br
ip link set veth-red netns red
ip link set veth-red-br master v-net-0               # plug it into the bridge
ip link set veth-red-br up                           # both ends must be up
ip -n red addr add 192.168.15.1/24 dev veth-red
ip -n red link set veth-red up

# blue: the same with veth-blue, veth-blue-br and 192.168.15.2/24
```

```bash
bridge link                                          # what is plugged into which bridge
```

Now red and blue reach each other, and a third namespace only needs its own cable.

## 4. Let the host join in

The host owns the bridge but has no address in `192.168.15.0/24`, so it can't talk to red. Give the bridge interface one:

```bash
ip addr add 192.168.15.5/24 dev v-net-0
ping 192.168.15.1
```

This address becomes the **gateway** for the namespaces.

## 5. Going out: routes and SNAT

Blue wants to reach another machine, `192.168.1.3`, on the host's real network. Three things are missing, as in [01](01-switching-and-routing.md#3-a-linux-host-as-a-router):

```bash
ip -n blue route add default via 192.168.15.5        # everything else goes to the host
sysctl -w net.ipv4.ip_forward=1                      # the host passes packets on
iptables -t nat -A POSTROUTING -s 192.168.15.0/24 ! -o v-net-0 -j MASQUERADE
```

Why the last one: the packet would arrive at `192.168.1.3` coming from `192.168.15.2`, an address that machine has never heard of, so its reply goes nowhere. **NAT** (network address translation) fixes that: the host replaces the source address with its own, remembers it, and passes the reply back to blue.

| Part of the command | Meaning |
|---|---|
| `-t nat` | The table for address translation |
| `-A POSTROUTING` | Add a rule for packets **about to leave** the host |
| `-s 192.168.15.0/24` | Only packets from our namespaces |
| `! -o v-net-0` | Not the ones staying on the bridge |
| `-j MASQUERADE` | Replace the source with the host's address (**SNAT**) |

## 6. Coming in: port forwarding (DNAT)

A web server runs in blue on port 80. Machines outside know only the host, `192.168.1.2`. A **port forward** says: whatever arrives at this port of the host goes to that address inside.

```bash
iptables -t nat -A PREROUTING -p tcp --dport 8080 -j DNAT --to-destination 192.168.15.2:80
curl http://192.168.1.2:8080                         # from another machine
```

| Part of the command | Meaning |
|---|---|
| `-A PREROUTING` | Add a rule for packets that **just arrived**, before routing decides where they go |
| `-p tcp --dport 8080` | TCP packets for port 8080 |
| `-j DNAT --to-destination 192.168.15.2:80` | Replace the destination with blue's address and port |

![Going out, SNAT or MASQUERADE: blue sends from 192.168.15.2, the host changes the source to its own address 192.168.1.2, and the other machine sees 192.168.1.2 and can reply. Coming in, DNAT or port forwarding: another machine sends to 192.168.1.2 port 8080, the host changes the destination to 192.168.15.2 port 80, and the web server in blue receives it](./diagrams/05-nat-and-port-forwarding.svg)

| | SNAT / MASQUERADE | DNAT / port forwarding |
|---|---|---|
| Changes | The **source** | The **destination** |
| Lets | Inside reach outside | Outside reach inside |
| Chain | `POSTROUTING` | `PREROUTING` |

The same pair of rules appears everywhere:

| Where | Going out | Coming in |
|---|---|---|
| Docker | Automatic for the `docker0` bridge | `docker run -p 8080:80` |
| Kubernetes | The CNI plugin masquerades Pod traffic that leaves the cluster | kube-proxy: ClusterIP and NodePort to a Pod ([02-09](../02-core-concepts/09-kube-proxy.md)) |
| A home router | All your devices share one public address | "Port forwarding" in its settings |

## 7. On a Kubernetes node

What you just built, with Kubernetes names:

| By hand | On a node |
|---|---|
| Namespace `red` | One network namespace **per Pod**, shared by its containers (so they reach each other on `localhost`) |
| `veth-red` | `eth0` inside the Pod |
| `veth-red-br` | `veth1a2b3c...` (or `cali...`) on the node |
| `v-net-0` | `cni0` with Flannel. Calico uses no bridge: it adds one route per Pod |
| You | The **CNI plugin**, for every Pod start and stop |

```bash
ip link                                    # on the node: cni0 and one veth per Pod
bridge link
ip netns                                   # Pod namespaces, named cni-<uuid> with containerd
crictl inspectp <pod-id> | grep netns      # which one belongs to a Pod
ip netns exec cni-<uuid> ip addr           # the Pod's network, even if its image has no tools
iptables -t nat -L -n | head               # NAT rules, including kube-proxy's
```

**If a ping between namespaces fails,** check in this order:

1. `/24` on both addresses: `ip -n red addr`. Without it there is no route
2. Everything `UP`: both cable ends **and** the bridge
3. Plugged in: `bridge link`
4. Outside only: default route, `ip_forward`, MASQUERADE
5. Firewall: `iptables -L FORWARD`. Docker, for one, sets its policy to `DROP`

## 8. Corrections to the slides

| Slide | Correct |
|---|---|
| `ip -n red addr add 192.168.15.1 dev veth-red` | Needs `/24`, as the course FAQ says. Without it: `Network is unreachable` |
| Bridge steps end after `veth-red` and `veth-blue` are up | `veth-red-br` and `veth-blue-br` must be up too, otherwise ping gets no reply |
| `iptables ... PREROUTING --dport 80 --to-destination ... -j DNAT` | Fails with `unknown option "--dport"`: `-p tcp` is missing, and `--to-destination` goes after `-j DNAT` |
| `lo` shown as `UP` in a new namespace | It's `DOWN`: `ip -n red link set lo up` if something needs `localhost` |
| ARP table of `blue` lists `192.168.15.2` | That's blue's own address. It lists red's, `192.168.15.1` |
| `arp` | Old net-tools command. Use `ip neigh` |
| FAQ: "disable IP tables all together" | On a cluster node this breaks Services. Add an allow rule instead |

---

## Exam angle

- **You won't build this in the exam.** You need to recognize it: "which bridge do the Pods on this node use?" (`ip -br addr`, look for `cni0`), "which interface belongs to the Pod network?".
- **It explains the errors:** Pods on one node reach each other but not Pods on another → routing between nodes, a CNI problem. Pods can't reach the internet → masquerading or `ip_forward`.
- **Same Pod = same namespace:** two containers in a Pod can't both listen on port 80.
- **Trap:** flushing `iptables` on a node to "rule out the firewall" removes kube-proxy's rules and breaks every Service there.

## References

- [Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/) — what Kubernetes requires from the network
- [Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/) — how kube-proxy uses the same NAT rules
- [ip-netns manual](https://man7.org/linux/man-pages/man8/ip-netns.8.html) — every `ip netns` command
