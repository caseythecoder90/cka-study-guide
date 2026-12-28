# 05 — Docker Networking

Docker does automatically what [04](04-network-namespaces.md) did by hand: a network namespace per container, a cable to a bridge, and NAT to get out and in. Kubernetes nodes don't run Docker, but a CNI plugin follows the same recipe, so this is a good place to see it on a real container.

---

## 1. Three networks

| `docker run ...` | The container gets | Reachable from outside |
|---|---|---|
| `--network none` | A namespace with only loopback | Not at all |
| `--network host` | **No** namespace: it uses the host's interfaces and ports | On the host's address, at the app's own port. No `-p` needed |
| nothing, or `--network bridge` | Its own namespace and address, plugged into the bridge `docker0` | Only through published ports (`-p`) |

![Three Docker networks. With --network none the container has only loopback and no connection to anything. With --network host the container has no network of its own and uses the host's eth0 (192.168.1.10) directly, so its port 80 is the host's port 80. With bridge, the default, container 1 (172.17.0.2) and container 2 (172.17.0.3) are each connected by a veth cable to docker0, a bridge with address 172.17.0.1, and reach the host's eth0 through NAT](./diagrams/06-docker-networks.svg)

**The catch with `host`:** ports are shared with the host and every other `host` container. A second nginx exits at once with `bind() to 0.0.0.0:80 failed (98: Address in use)`. In Kubernetes the same choice is `hostNetwork: true`, used by kube-proxy and the control-plane Pods.

## 2. Walkthrough: follow one container

Run this on Linux with Docker Engine, as root. (Docker Desktop hides `docker0` inside a virtual machine. On Windows, install Docker Engine inside a WSL2 Ubuntu.)

**Step 1. The bridge exists before any container.**

```bash
docker network ls                    # bridge, host, none
ip -br addr show docker0
```

```text
docker0          DOWN           172.17.0.1/16
```

Docker calls the network `bridge`; Linux calls the interface `docker0`. `DOWN` only means that nothing is plugged in yet.

**Step 2. Start a container and look at both ends of its cable.**

```bash
docker run -d --name web nginx:alpine
ip -br link | grep -E 'docker0|veth'                 # the host's end
PID=$(docker inspect -f '{{.State.Pid}}' web)        # the container's process on the host
nsenter -t $PID -n ip -br addr                       # the container's end
nsenter -t $PID -n ip route
```

```text
docker0          UP
veth2b652a7@if2  UP
```

```text
eth0@if7         UP             172.17.0.2/16
default via 172.17.0.1 dev eth0
```

- `docker0` is now `UP`, with one cable plugged in. `bridge link` shows `master docker0`.
- The container's `eth0` is the other end of that cable. **`@if7` means "my other end is interface number 7"**: `ip link` on the host shows number 7, the `veth`.
- Its default gateway is `docker0`.

`nsenter -t <pid> -n` runs a command in that process's network namespace. It works for any container, also under containerd, and uses the host's tools, so the image doesn't need `ip`.

**Step 3. Who can reach it?**

```bash
IP=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' web)
curl -s -o /dev/null -w '%{http_code}\n' http://$IP                    # from the host: 200
```

The host can, because it has an address on the bridge. Another machine can't: it has no route to `172.17.0.0/16`, and Docker blocks direct access anyway.

**Step 4. Publish a port.**

```bash
docker run -d --name web-pub -p 8080:80 nginx:alpine                   # host port : container port
sleep 2                                                                # give nginx a moment
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080         # 200
docker port web-pub
```

Now other machines can open `http://<host's address>:8080`. Find the rule that does it:

```bash
iptables -t nat -S DOCKER
```

```text
-A DOCKER ! -i docker0 -p tcp -m tcp --dport 8080 -j DNAT --to-destination 172.17.0.3:80
```

This is the DNAT rule from [04](04-network-namespaces.md#6-coming-in-port-forwarding-dnat): whatever arrives at port 8080 goes to the container's port 80. Docker keeps its rules in a chain of its own, called `DOCKER`. The way out is there too:

```bash
iptables -t nat -S POSTROUTING                       # -s 172.17.0.0/16 ! -o docker0 -j MASQUERADE
```

**Step 5. Reach containers by name.**

```bash
docker network create appnet                         # your own bridge
docker run -d --name api --network appnet nginx:alpine
docker run --rm --network appnet busybox:1.36 wget -qO- http://api | grep title
ip -br link | grep br-                               # one more bridge on the host: br-<id>
```

**Names work on networks you create, not on the default `bridge`** (`wget: bad address 'web'`). Docker answers them with its own DNS server, `127.0.0.11`. Containers on different networks can't reach each other. That makes a network per application the normal choice, and it's what Docker Compose does.

**Step 6. Clean up.**

```bash
docker rm -f web web-pub api
docker network rm appnet
```

## 3. Publishing a port safely

| Option | Who can connect |
|---|---|
| `-p 8080:80` | **Everyone who can reach the host**, on all its addresses |
| `-p 127.0.0.1:8080:80` | Only the host itself, for example a reverse proxy running there |
| `-P` | Everyone, on random high ports |

**Docker's rules act before `ufw`.** On Ubuntu, a published port is open even if `ufw` blocks it. For a container that only a local proxy or tunnel should use, publish on `127.0.0.1`. For real filtering, add rules to the chain `DOCKER-USER`.

## 4. Docker and Kubernetes side by side

| Docker | Kubernetes |
|---|---|
| Namespace per **container** | Namespace per **Pod**: its containers share it |
| Bridge `docker0`, `172.17.0.0/16`, the same on every host | The CNI plugin's network, e.g. `cni0`: a **different range per node**, so Pods reach each other across nodes without NAT |
| `-p 8080:80` | Service of type NodePort |
| DNS on your own networks (`127.0.0.11`) | CoreDNS, for the whole cluster |
| `--network host` | `hostNetwork: true` |
| Docker sets it all up | The container runtime calls the CNI plugin |

The range row is why Docker's model isn't enough for a cluster: every host uses the same `172.17.0.0/16`, so a container on one host can't address one on another.

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| `docker0` with `172.17.0.1/24` | `/16` |
| `iptables ... --dport 8080 --to-destination 80` | Needs `-p tcp` and an address: `--to-destination 172.17.0.3:80`. `80` alone gives `Bad IP address "80"` |
| `ip netns` lists the container's namespace | It lists nothing: Docker doesn't register them there. Use `nsenter -t <pid> -n`, or link the file from `docker inspect -f '{{.NetworkSettings.SandboxKey}}'` into `/var/run/netns/` |
| Pairs are always odd and even (`if7` and `if8`) | Not on current versions: here `eth0` is number 2. Read the `@if` number instead |
| All three containers labelled `b3165c10a92b` | Each has its own namespace |
| `curl http://172.17.0.3:80` from outside: `No route to host` | The point holds, but on current Docker the request usually just times out |
| `docker run -p 8080:80 ngnix` | `nginx` |

---

## Exam angle

- **No Docker on exam nodes.** What carries over is reading a node: bridge, `veth` interfaces, `@if` numbers, `nsenter`.
- **Look inside a Pod's network from its node:** `crictl inspect <container-id> | grep '"pid"'`, then `nsenter -t <pid> -n ip addr`.
- **"Which bridge do Pods use on this node?":** `ip link show type bridge`.
- **`hostNetwork: true`:** two such Pods with the same port can't run on one node. If the port is listed under `ports`, the second stays `Pending`; if not, it starts and crashes with `Address in use`.

## References

- [Docker: Bridge network driver](https://docs.docker.com/engine/network/drivers/bridge/) — default bridge versus your own
- [Docker: Port publishing and mapping](https://docs.docker.com/engine/network/port-publishing/) — `-p` forms, binding to `127.0.0.1`
- [Docker: Packet filtering and firewalls](https://docs.docker.com/engine/network/packet-filtering-firewalls/) — `DOCKER-USER`, Docker and `ufw`
- [Kubernetes: Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/) — what changes with many nodes
