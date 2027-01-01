# 10 — Service Networking

How to create Services is in [02-14](../02-core-concepts/14-services.md). This chapter is about what happens underneath: where a Service's address comes from, why it works on every node, and where you can see it.

---

## 1. A Service is a rule, not a thing

A Pod has a network namespace, an interface and a process that listens. **A Service has none of these.** Its address is on no interface, and nothing listens on it. It's an entry in the API, which every node turns into a rule:

> Traffic for `10.103.132.104`, port `3306` → send it to `10.244.1.2`, port `3306`

| Question | Answer |
|---|---|
| Who gives a Service its address? | The **API server**, from the range `--service-cluster-ip-range` |
| Who writes the rules? | **kube-proxy**, on every node |
| How does it know the Pods? | From the Service's **EndpointSlices**: the addresses of its ready Pods |
| Who forwards the traffic? | The node's **kernel**. kube-proxy only writes rules; traffic doesn't pass through it |
| Why does it work on every node? | Every node has the **same** rules |
| Where can I see them? | `iptables-save -t nat` on any node |

![A Pod on any node sends to ClusterIP 10.102.65.236 port 80, or a user outside sends to any node on port 30080. On that node, rules in the kernel written by kube-proxy, the same on every node, check whether it matches a Service (KUBE-SERVICES, KUBE-NODEPORTS), pick one Pod at random (KUBE-SVC), and change the destination with DNAT (KUBE-SEP). The packet goes to the web Pod on node1 at 10.244.1.3:8080 or the one on node2 at 10.244.2.2:8080](./diagrams/10-service-rules.svg)

After the destination is changed, it's an ordinary packet to a Pod, and the Pod network delivers it ([08](08-pod-networking.md)). **Services sit on top of Pod networking**: if Pods can't reach each other, Services can't work either.

## 2. ClusterIP and NodePort

| | ClusterIP | NodePort |
|---|---|---|
| Works from | Pods and nodes of **this cluster** only | Also from outside, at `<any node's IP>:<nodePort>` |
| What's added | One rule for the address and port | The ClusterIP rule **plus** one for the node port, on every node |

- **A NodePort works on every node,** even one without a matching Pod: the node forwards to a Pod elsewhere.
- **The rule is for an address and a port together.** A ClusterIP doesn't answer `ping` and refuses other ports. Test with `curl` or `nc`, never `ping`.
- **The Pod sees a different client address for a NodePort:** the node's, not the user's. The node uses NAT so that the reply comes back through it.

`externalTrafficPolicy: Local` keeps the real client address. The price: a node then only forwards to its **own** Pods, and nodes without one don't answer. The default is `Cluster`.

## 3. The address ranges

Three ranges, which must not overlap:

| Range | Default with kubeadm | Set by | Look it up |
|---|---|---|---|
| Nodes | Your network | You | `k get nodes -o wide` |
| Pods | None: `--pod-network-cidr` | `kubeadm init` | `--cluster-cidr` in the kube-controller-manager manifest |
| **Services** | `10.96.0.0/12` (to `10.111.255.255`) | `--service-cidr` at `kubeadm init` | See below |

```bash
grep service-cluster-ip-range /etc/kubernetes/manifests/kube-apiserver.yaml
k get servicecidrs                              # the same, from the API
```

The address `10.96.0.1` is always the `kubernetes` Service, the API server; `10.96.0.10` is usually DNS.

## 4. See the rules

For a Service `web` (NodePort 30080, two Pods). On any node:

```bash
sudo iptables-save -t nat | grep web
```

```text
-A KUBE-SERVICES -d 10.102.65.236/32 -p tcp ... --dport 80 -j KUBE-SVC-GJ7XLGKTVRIQIXZV
-A KUBE-NODEPORTS -p tcp ... --dport 30080 -j KUBE-EXT-GJ7XLGKTVRIQIXZV
-A KUBE-SEP-CY46DRFGK2Y76YC5 -p tcp ... -j DNAT --to-destination 10.244.1.3:8080
-A KUBE-SEP-25HJSV6UKSNXFNVE -p tcp ... -j DNAT --to-destination 10.244.2.2:8080
```

| Chain | Meaning |
|---|---|
| `KUBE-SERVICES` | The list of all ClusterIPs |
| `KUBE-NODEPORTS` | The list of all node ports |
| `KUBE-EXT-...` | Extra step for traffic from outside |
| `KUBE-SVC-...` | One Service: picks a Pod at random |
| `KUBE-SEP-...` | One Pod ("service endpoint"): the DNAT rule |

You don't need to read these for the exam. Two things are enough: **is the Service listed**, and **are there `DNAT` lines with the right Pod addresses**.

## 5. kube-proxy's mode

| Mode | Status |
|---|---|
| `iptables` | Default today |
| `nftables` | The successor; planned to become the default in 1.40 |
| `ipvs` | Deprecated since 1.35 |
| `userspace` | Removed in 1.26 |

```bash
curl -s localhost:10249/proxyMode                                   # on a node
k -n kube-system get cm kube-proxy -o yaml | grep mode              # "" = the default
k -n kube-system logs ds/kube-proxy | grep -i proxier               # Using iptables Proxier
```

In `nftables` mode, look with `sudo nft list ruleset`. Cilium can replace kube-proxy altogether; then there are no such rules.

## 6. Troubleshooting a Service

Go from the Service to the Pod:

```bash
k describe svc web                                            # Endpoints, TargetPort
k get endpointslices -l kubernetes.io/service-name=web        # the Pods' addresses
k get pods -l <selector> -o wide                              # do any match? Ready?
k run t --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- -T 3 http://<pod IP>:<targetPort>
k run t --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- -T 3 http://<cluster IP>:<port>
k -n kube-system get pods -l k8s-app=kube-proxy -o wide       # one per node, Running?
```

| Symptom | Cause |
|---|---|
| `connection refused` on the ClusterIP, no endpoints | The selector matches no Pod, or the Pods aren't Ready. **The most common one** |
| `connection refused`, endpoints exist | `targetPort` isn't the port the application listens on. Check whether the Pod IP works |
| Works by IP, not by name | DNS, not the Service ([03](03-coredns-basics.md#4-commands)) |
| Pod IP works, ClusterIP times out on **one** node | kube-proxy on that node |
| New Services fail, old ones work | **kube-proxy is down.** Its rules stay in the kernel, so old Services keep working, but nothing is updated: a deleted Pod's address stays in the rules |
| NodePort works on some nodes only | `externalTrafficPolicy: Local`, or a firewall |
| NodePort works from a node but not from outside | Firewall: 30000-32767 |

## 7. Corrections to the slides

| Slide | Correct |
|---|---|
| Modes `userspace`, `iptables`, `ipvs` | `userspace` is gone, `ipvs` is deprecated, `nftables` is missing |
| The transcript: userspace "by creating ipvs rules" | Three separate modes run together by the transcript |
| `cat /var/log/kube-proxy.log` | On kubeadm it's a Pod: `k -n kube-system logs ds/kube-proxy` |
| Service range default `10.0.0.0/24` | The API server's own default. kubeadm sets `10.96.0.0/12` |
| Forwarding table for `10.99.13.178:80`, but the Service shown is `10.103.132.104`, port 3306 | Two different examples on one slide |
| The Service drawn inside one node | It's on no node: every node has its rules |
| `ps aux \| grep kube-api-server` | The process is called `kube-apiserver` |

---

## Exam angle

- **"What's the Service IP range?":** `--service-cluster-ip-range` in the kube-apiserver manifest. **"The Pod range?":** `--cluster-cidr` in the kube-controller-manager manifest. They're asked together.
- **"Which mode does kube-proxy use?":** its logs or ConfigMap.
- **"The application isn't reachable through its Service":** look at the endpoints first. Empty means selector or readiness; filled means `targetPort`.
- **How does kube-proxy run on every node?** As a DaemonSet.
- **Trap:** using `ping` to test a Service.

## References

- [Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/) — "Proxy modes", "IP address assignment to Services", "External traffic policy"
- [Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/) — the whole check order, step by step
- [Service](https://kubernetes.io/docs/concepts/services-networking/service/) — types and YAML
