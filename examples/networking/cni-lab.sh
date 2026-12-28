#!/usr/bin/env bash
# Plays the part of the container runtime: calls the real CNI "bridge" plugin by hand
# to give two empty network namespaces ("Pods") an address, a cable and a route.
# Needs root, iproute2, iptables, curl. Downloads the CNI plugins to a temporary folder. Cleans up on exit.
#   sudo ./cni-lab.sh
set -u
VERSION=v1.9.0
DIR=$(mktemp -d)
cleanup() {
  for p in lab-pod1 lab-pod2; do cni DEL "$p" >/dev/null 2>&1; ip netns del "$p" 2>/dev/null; done
  ip link del cni-lab0 2>/dev/null
  rm -rf "$DIR"
}
trap cleanup EXIT

curl -sfL "https://github.com/containernetworking/plugins/releases/download/$VERSION/cni-plugins-linux-amd64-$VERSION.tgz" \
  | tar -xz -C "$DIR" || { echo "could not download the plugins"; exit 1; }

# The network configuration: on a node this is a file in /etc/cni/net.d/
cat > "$DIR/lab.conf" <<JSON
{
  "cniVersion": "1.0.0",
  "name": "lab",
  "type": "bridge",
  "bridge": "cni-lab0",
  "isGateway": true,
  "ipMasq": true,
  "ipam": {
    "type": "host-local",
    "dataDir": "$DIR/ipam",
    "ranges": [[{ "subnet": "10.244.9.0/24" }]],
    "routes": [{ "dst": "0.0.0.0/0" }]
  }
}
JSON

# cni ADD|DEL <namespace>: parameters in environment variables, the configuration on standard input
cni() {
  CNI_COMMAND=$1 CNI_CONTAINERID=$2 CNI_NETNS=/var/run/netns/$2 CNI_IFNAME=eth0 CNI_PATH=$DIR \
    "$DIR/bridge" < "$DIR/lab.conf"
}

ip netns add lab-pod1
ip netns add lab-pod2
echo "== Before: only loopback"
ip -n lab-pod1 -br addr

echo; echo "== ADD: the plugin answers with what it created"
cni ADD lab-pod1 | grep -E '"address"|"gateway"'
cni ADD lab-pod2 | grep -E '"address"|"gateway"'

echo; echo "== After: address, default route, and a bridge on the host"
ip -n lab-pod1 -br addr show eth0
ip -n lab-pod1 route
ip -br addr show cni-lab0

echo; echo "== Pod 1 pings Pod 2"
ip netns exec lab-pod1 ping -c1 -W1 10.244.9.3 | grep received

echo; echo "== Addresses in use, one file each"
ls "$DIR/ipam/lab" | grep 10.244

echo; echo "== DEL: everything for Pod 1 is gone"
cni DEL lab-pod1
ip -n lab-pod1 -br addr
ls "$DIR/ipam/lab" | grep 10.244
