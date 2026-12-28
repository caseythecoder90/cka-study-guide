#!/usr/bin/env bash
# Three hosts on one Linux machine: A -- B -- C, with B as the router.
# Shows what is missing at each step until A can ping C. Needs root and iproute2.
# Everything runs in network namespaces (lab-a, lab-b, lab-c), removed on exit.
#   sudo ./routing-lab.sh
set -u
cleanup() { for h in a b c; do ip netns del "lab-$h" 2>/dev/null; done; }
trap cleanup EXIT
on() { local h=$1; shift; ip netns exec "lab-$h" "$@"; }
try() { echo; echo "== $1"; on a ping -c1 -W1 192.168.2.5 2>&1 | grep -E 'unreachable|received'; }

for h in a b c; do ip netns add "lab-$h"; done
ip link add eth0 netns lab-a type veth peer name eth0 netns lab-b    # cable A-B
ip link add eth1 netns lab-b type veth peer name eth0 netns lab-c    # cable B-C

on a ip addr add 192.168.1.5/24 dev eth0; on a ip link set eth0 up
on b ip addr add 192.168.1.6/24 dev eth0; on b ip link set eth0 up
on b ip addr add 192.168.2.6/24 dev eth1; on b ip link set eth1 up
on c ip addr add 192.168.2.5/24 dev eth0; on c ip link set eth0 up
on b sysctl -qw net.ipv4.ip_forward=0
sleep 1

try "1. No route on A"
on a ip route add 192.168.2.0/24 via 192.168.1.6
try "2. Route on A, none back on C"
on c ip route add 192.168.1.0/24 via 192.168.2.6
try "3. Routes on both, B doesn't forward"
on b sysctl -qw net.ipv4.ip_forward=1
try "4. B forwards"

echo; echo "== A's routing table"; on a ip route
