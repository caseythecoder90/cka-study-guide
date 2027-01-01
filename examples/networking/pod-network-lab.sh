#!/usr/bin/env bash
# A three-node "cluster" on one Linux machine, to see how Pods reach each other.
#   node1 192.168.1.11  Pods 10.244.1.0/24 : pod-a 10.244.1.2, pod-b 10.244.1.3
#   node2 192.168.1.12  Pods 10.244.2.0/24 : pod-c 10.244.2.2
#   node3 192.168.1.13  Pods 10.244.3.0/24 : pod-d 10.244.3.2
# Needs root, iproute2, curl, python3. Nodes and Pods are network namespaces, removed on exit.
#   sudo ./pod-network-lab.sh
set -u
WEB=; LOG=$(mktemp); WWW=$(mktemp -d)
ALL="lan node1 node2 node3 pod-a pod-b pod-c pod-d"
cleanup() { [ -n "$WEB" ] && kill "$WEB" 2>/dev/null; for n in $ALL; do ip netns del "lab-$n" 2>/dev/null; done; rm -rf "$LOG" "$WWW"; }
trap cleanup EXIT
on() { local n=$1; shift; ip netns exec "lab-$n" "$@"; }
try() { printf '   %-6s -> %-11s ' "$1" "$2"; on "$1" ping -c1 -W1 "$2" 2>&1 | grep -oE 'Destination Net Unreachable|[01] received' | head -1; }

for n in $ALL; do ip netns add "lab-$n"; ip -n "lab-$n" link set lo up; done

# the network between the nodes: a switch with one cable per node
on lan ip link add lan0 type bridge; on lan ip link set lan0 up
for i in 1 2 3; do
  ip link add eth0 netns "lab-node$i" type veth peer name "port$i" netns lab-lan
  on lan ip link set "port$i" master lan0; on lan ip link set "port$i" up
  on "node$i" ip addr add "192.168.1.1$i/24" dev eth0; on "node$i" ip link set eth0 up
  on "node$i" sysctl -qw net.ipv4.ip_forward=1
done

# once per node: a bridge with its own slice of the Pod network
for i in 1 2 3; do
  on "node$i" ip link add cni0 type bridge
  on "node$i" ip addr add "10.244.$i.1/24" dev cni0
  on "node$i" ip link set cni0 up
done

# once per Pod: what a CNI plugin does on ADD
add_pod() {  # add_pod <pod> <node> <address> <gateway>
  ip link add eth0 netns "lab-$1" type veth peer name "veth-$1" netns "lab-$2"
  on "$2" ip link set "veth-$1" master cni0
  on "$2" ip link set "veth-$1" up
  on "$1" ip addr add "$3/24" dev eth0
  on "$1" ip link set eth0 up
  on "$1" ip route add default via "$4"
}
add_pod pod-a node1 10.244.1.2 10.244.1.1
add_pod pod-b node1 10.244.1.3 10.244.1.1
add_pod pod-c node2 10.244.2.2 10.244.2.1
add_pod pod-d node3 10.244.3.2 10.244.3.1
sleep 1

echo "== 1. Bridges and Pods exist. The nodes know nothing about each other's Pods"
try pod-a 10.244.1.3
try pod-a 10.244.2.2

echo; echo "== 2. Each node gets one route per other node"
for i in 1 2 3; do for j in 1 2 3; do
  [ $i = $j ] || on "node$i" ip route add "10.244.$j.0/24" via "192.168.1.1$j"
done; done
try pod-a 10.244.2.2
try pod-a 10.244.3.2
try pod-d 10.244.1.3

echo; echo "== 3. node1's routing table"
on node1 ip route

echo; echo "== 4. No NAT: pod-c sees pod-a's own address"
on pod-c python3 -I -m http.server 80 --directory "$WWW" >/dev/null 2>"$LOG" &
WEB=$!
sleep 1
on pod-a curl --noproxy '*' -s -m 2 -o /dev/null http://10.244.2.2
echo "   request in pod-c's log came from: $(cut -d' ' -f1 "$LOG" | head -1)"
