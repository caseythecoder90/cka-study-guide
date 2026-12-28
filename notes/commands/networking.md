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
