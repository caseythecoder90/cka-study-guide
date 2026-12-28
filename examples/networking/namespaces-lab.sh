#!/usr/bin/env bash
# Network namespaces, a bridge, NAT and port forwarding, step by step on one Linux machine.
#   lab-red, lab-blue : two "containers" on the bridge v-net-0
#   lab-host          : the host they run on (its own namespace, so your machine's rules are untouched)
#   lab-lan           : another machine on the host's network
# Needs root, iproute2, iptables, curl, python3. Everything is removed on exit.
#   sudo ./namespaces-lab.sh
set -u
WEB=
cleanup() { [ -n "$WEB" ] && kill "$WEB" 2>/dev/null; for n in red blue host lan; do ip netns del "lab-$n" 2>/dev/null; done; }
trap cleanup EXIT
on() { local n=$1; shift; ip netns exec "lab-$n" "$@"; }
step() { echo; echo "== $1"; }
try_ping() { echo -n "   $1 pings $2: "; on "$1" ping -c1 -W1 "$2" 2>&1 | grep -oE 'Network is unreachable|[0-9] received'; }
try_web() { echo -n "   lan opens http://192.168.1.2:8080: "; on lan curl --noproxy '*' -s -m 2 http://192.168.1.2:8080 || echo "failed"; }

for n in red blue host lan; do ip netns add "lab-$n"; ip -n "lab-$n" link set lo up; done

step "1. Bridge on the host, one cable per namespace"
on host ip link add v-net-0 type bridge                     # a virtual switch
on host ip link set v-net-0 up
i=1
for n in red blue; do
  on host ip link add "veth-$n" type veth peer name "veth-$n-br"    # a cable with two ends
  on host ip link set "veth-$n" netns "lab-$n"                      # move one end into the namespace
  on host ip link set "veth-$n-br" master v-net-0                   # plug the other end into the switch
  on host ip link set "veth-$n-br" up
  on "$n" ip addr add "192.168.15.$i/24" dev "veth-$n"
  on "$n" ip link set "veth-$n" up
  i=$((i + 1))
done
sleep 1
try_ping red 192.168.15.2

step "2. Give the host an address on the bridge"
on host ip addr add 192.168.15.5/24 dev v-net-0
try_ping host 192.168.15.1

ip link add eth0 netns lab-host type veth peer name eth0 netns lab-lan    # the host's real network
on host ip addr add 192.168.1.2/24 dev eth0; on host ip link set eth0 up
on lan ip addr add 192.168.1.3/24 dev eth0; on lan ip link set eth0 up
on host iptables -P FORWARD ACCEPT
sleep 1

step "3. blue to another machine: no route yet"
try_ping blue 192.168.1.3

step "4. Default route and forwarding, but nobody can reply to 192.168.15.2"
on blue ip route add default via 192.168.15.5
on host sysctl -qw net.ipv4.ip_forward=1
try_ping blue 192.168.1.3

step "5. MASQUERADE: the host puts its own address on outgoing packets"
on host iptables -t nat -A POSTROUTING -s 192.168.15.0/24 ! -o v-net-0 -j MASQUERADE
try_ping blue 192.168.1.3

step "6. A web server in blue, not reachable from outside"
on blue python3 -m http.server 80 --directory "$(mktemp -d)" >/dev/null 2>&1 &
WEB=$!
sleep 1
try_web | head -1

step "7. DNAT: forward the host's port 8080 to blue's port 80"
on host iptables -t nat -A PREROUTING -p tcp --dport 8080 -j DNAT --to-destination 192.168.15.2:80
echo -n "   lan opens http://192.168.1.2:8080: "
on lan curl --noproxy '*' -s -m 2 -o /dev/null -w 'HTTP %{http_code}\n' http://192.168.1.2:8080
