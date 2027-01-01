# Networking commands

Interfaces, addresses and routes on a node. Chapters in [`../09-networking/`](../09-networking/).

## Interfaces and routes

Chapter: [09-01](../09-networking/01-switching-and-routing.md).

```bash
ip -br addr                                    # name, state, address: one line each
ip link show eth0                              # state, MAC address
ip route                                       # routing table; default = default gateway
ip route get <ip>                              # which gateway and interface would be used
ip addr add 192.168.1.10/24 dev eth0 ; ip link set eth0 up
ip route add 192.168.2.0/24 via 192.168.1.1    # not kept after a reboot
ip route add default via 192.168.1.1
ip route del 192.168.2.0/24
```

## IP forwarding

```bash
sysctl net.ipv4.ip_forward                     # must be 1 on a node
echo 'net.ipv4.ip_forward = 1' | sudo tee /etc/sysctl.d/k8s.conf
sudo sysctl --system                           # apply, and keep after a reboot
```

## Name resolution

Chapter: [09-02](../09-networking/02-dns-basics.md).

```bash
cat /etc/hosts /etc/resolv.conf ; grep hosts: /etc/nsswitch.conf
getent hosts <name>                            # like an application: /etc/hosts included
nslookup <name> [<server>]                     # DNS only
dig +short <name> ; dig +search <short-name>
k run t --rm -it --image=busybox:1.36 --restart=Never -- nslookup web.dev.svc.cluster.local
k exec <pod> -- cat /etc/resolv.conf           # nameserver, search, ndots
k get svc -n kube-system kube-dns              # the address Pods use for DNS
```

## CoreDNS

Chapter: [09-03](../09-networking/03-coredns-basics.md).

```bash
k -n kube-system get deploy,pods,svc -l k8s-app=kube-dns
k -n kube-system get cm coredns -o yaml > coredns-backup.yaml   # before any change
k -n kube-system edit cm coredns                                # the Corefile
k -n kube-system rollout restart deploy coredns
k -n kube-system logs -l k8s-app=kube-dns                       # Corefile errors name the line
grep -A2 clusterDNS /var/lib/kubelet/config.yaml                 # on a node: the DNS address given to Pods
```

## Network namespaces, bridges, NAT

Chapter: [09-04](../09-networking/04-network-namespaces.md).

```bash
ip netns ; ip -n <ns> addr ; ip netns exec <ns> <command>   # list; look inside; run inside
bridge link                                    # interfaces plugged into a bridge
ip link show type bridge                       # cni0, docker0
ip neigh                                       # ARP table: IP to MAC
crictl inspectp <pod-id> | grep netns          # a Pod's network namespace
iptables -t nat -L -n                          # NAT rules (look, don't flush)
iptables -t nat -A POSTROUTING -s 192.168.15.0/24 ! -o v-net-0 -j MASQUERADE                      # out
iptables -t nat -A PREROUTING -p tcp --dport 8080 -j DNAT --to-destination 192.168.15.2:80        # in
```

## Docker networks, and looking inside a container

Chapter: [09-05](../09-networking/05-docker-networking.md).

```bash
docker network ls ; ip -br addr show docker0
docker run -d -p 8080:80 nginx:alpine          # published to everyone; -p 127.0.0.1:8080:80 = this host only
docker network create appnet                   # containers on it find each other by name
iptables -t nat -S DOCKER                      # the DNAT rules behind -p
PID=$(docker inspect -f '{{.State.Pid}}' <container>)      # Kubernetes node: crictl inspect <id> | grep '"pid"'
nsenter -t $PID -n ip addr                     # the container's network, with the host's tools
```

## CNI

Chapter: [09-06](../09-networking/06-container-network-interface.md).

```bash
ls /etc/cni/net.d/                             # on a node: which plugin; the first file by name wins
cat /etc/cni/net.d/*.conflist                  # "type" = the program in /opt/cni/bin
ls /opt/cni/bin/                               # installed, not necessarily used
sudo tail /var/log/calico/cni/cni.log          # Calico's plugin log on the node
k get pods -A -o wide | grep -Ei 'calico|cilium|flannel'      # one per node
k describe node <node> | grep -A8 Conditions   # "cni plugin not initialized"
journalctl -u containerd --since '10 min ago' | grep -i cni
```

## Nodes and ports

Chapter: [09-07](../09-networking/07-cluster-node-networking.md).

```bash
k get nodes -o wide                            # INTERNAL-IP; find its interface with ip -br addr
sudo ss -tlnp                                  # listening TCP ports and their programs
sudo ss -tlnp | grep kube-scheduler
sudo ss -tnp | grep '"etcd"' | grep -c ':2379 '        # etcd's open client connections
nc -zv -w 2 <node> 6443                        # refused = nothing listening; timed out = firewall
sudo cat /sys/class/dmi/id/product_uuid        # must differ on every node
```

## Pod network

Chapter: [09-08](../09-networking/08-pod-networking.md).

```bash
k get pods -A -o wide                          # Pod addresses and nodes
k get nodes -o custom-columns=NODE:.metadata.name,PODS:.spec.podCIDR      # each node's slice (not with Calico)
grep cluster-cidr /etc/kubernetes/manifests/kube-controller-manager.yaml  # the cluster's Pod range
ip route get <pod IP>                          # on a node: which way a packet goes
k run t --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- -T 3 http://<pod IP>:<port>
```

## Pod addresses (IPAM)

Chapter: [09-09](../09-networking/09-ipam.md).

```bash
ls /var/lib/cni/networks/<network name>/       # on a node: one file per used address (host-local)
k get nodes -o custom-columns=NODE:.metadata.name,PODS:.spec.podCIDR
k get ippools.crd.projectcalico.org -o yaml | grep -E 'cidr|blockSize'    # Calico: range
k get blockaffinities.crd.projectcalico.org    # Calico: which node owns which block
```

## Service networking

Chapter: [09-10](../09-networking/10-service-networking.md).

```bash
grep service-cluster-ip-range /etc/kubernetes/manifests/kube-apiserver.yaml     # Service range
grep cluster-cidr /etc/kubernetes/manifests/kube-controller-manager.yaml        # Pod range
k get endpointslices -l kubernetes.io/service-name=<svc>                        # empty = selector or readiness
sudo iptables-save -t nat | grep <svc>         # on a node: kube-proxy's rules; DNAT lines = Pods
curl -s localhost:10249/proxyMode              # on a node
k -n kube-system logs ds/kube-proxy | grep -i proxier
```

## Cluster DNS names

Chapter: [09-11](../09-networking/11-cluster-dns.md). `busybox:1.28`, because newer versions fail on short names with a dot.

```bash
k run t --rm -it --image=busybox:1.28 --restart=Never -- nslookup <svc>.<namespace>
k run t --rm -it --image=busybox:1.28 --restart=Never -- nslookup 10-244-2-5.<namespace>.pod.cluster.local  # Pod, by IP
k run t --rm -it --image=busybox:1.28 --restart=Never -- nslookup kubernetes.default      # does DNS work at all?
nslookup <svc>.<namespace>.svc.cluster.local 10.96.0.10                                   # from a node
```
