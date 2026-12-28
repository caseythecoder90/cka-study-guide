# 02 — DNS Basics on Linux

Hosts reach each other by IP address; people and applications use names. **Name resolution** turns `db` into `192.168.1.11`. This chapter covers how a Linux host does it. A Pod does it the same way, with the same files, only with CoreDNS as the server.

![An application such as ping web asks the resolver. /etc/nsswitch.conf says hosts: files dns, so it first looks in /etc/hosts and stops if the name is there. If not, it reads /etc/resolv.conf (nameserver 192.168.1.100, search mycompany.com) and asks that DNS server on port 53 for web.mycompany.com. The server answers for its own names or from its cache, and forwards every other name to an upstream DNS server such as 8.8.8.8](./diagrams/02-name-resolution-order.svg)

| File | Job |
|---|---|
| `/etc/hosts` | Names this host knows by itself |
| `/etc/resolv.conf` | Which DNS server to ask, and which domains to try |
| `/etc/nsswitch.conf` | Which of the two comes first |

---

## 1. /etc/hosts

One line per address, with one or more names:

```text
192.168.1.11   db
192.168.1.12   nfs nfs.mycompany.com
```

```bash
echo '192.168.1.11 db' | sudo tee -a /etc/hosts
getent hosts db
```

- **Only this host sees it**, and nothing checks it. The other machine may call itself `host-2`; you can even point `www.google.com` at your own server.
- **It doesn't scale.** Every host needs every entry, and one changed IP means editing all of them. That's why names moved to a central **DNS server**.

## 2. /etc/resolv.conf

```text
nameserver 192.168.1.100
search mycompany.com prod.mycompany.com
```

**`nameserver`** is the DNS server's IP address. You can list up to three; the next is used only if one **doesn't answer**. "No such name" is an answer, so a second server is not a place for extra names.

**`search`** lets you use short names. For `web`, the resolver tries `web.mycompany.com`, then `web.prod.mycompany.com`:

```text
$ ping web
PING web.mycompany.com (192.168.1.11) 56(84) bytes of data.
```

Without `search`, only the full name works.

**`options ndots:N`** decides what counts as short: a name with fewer than N dots goes through the search list first. The normal value is 1; **in Pods it's 5**.

On many systems this file is generated (`systemd-resolved`, NetworkManager), so edits disappear. Check where it points with `ls -l /etc/resolv.conf`.

## 3. Which one wins: /etc/nsswitch.conf

```text
hosts: files dns
```

`files` is `/etc/hosts`, `dns` is the DNS server. With this usual order, **`/etc/hosts` wins** if both have the name. Swapping them to `dns files` reverses it.

## 4. The DNS server and domain names

A company's DNS server answers for its own names and **forwards** everything else to a public one, such as `8.8.8.8`. Clients then need only one `nameserver`.

Names are read from right to left, one level per dot:

| Part of `apps.google.com.` | Level |
|---|---|
| `.` (usually left out) | Root |
| `com` | Top-level domain: the general purpose (`.com`, `.org`, `.io`) |
| `google` | The domain: registered by one owner |
| `apps` | Subdomain: whatever the owner wants |

A name nobody has cached is found by following those levels:

1. Your host asks your organization's DNS server.
2. That server (or its upstream) asks a **root** server, which says who handles `.com`.
3. The **`.com`** server says who handles `google.com`.
4. **Google's** server returns the address of `apps.google.com`.
5. The answer is **cached** for its TTL (time to live), so the next request is answered immediately. It's also why a changed record can take a while to show up.

Kubernetes uses the same structure inside the cluster: in `web.dev.svc.cluster.local`, the domain is `cluster.local` and `dev` is the namespace.

## 5. Record types

| Type | Maps | Example |
|---|---|---|
| `A` | Name → IPv4 address | `web` → `192.168.1.1` |
| `AAAA` | Name → IPv6 address | `web` → `2001:db8::7334` |
| `CNAME` | Name → **another name** (an alias) | `eat.example.com` → `food.example.com` |
| `SRV` | Service → port and host | Used by Kubernetes for named ports |
| `PTR` | Address → name | Reverse lookups |

In Kubernetes, a normal Service gets an A record with its ClusterIP, and an `ExternalName` Service is a CNAME.

## 6. Tools

```bash
getent hosts db                      # like an application: nsswitch order, /etc/hosts included
nslookup web.mycompany.com           # asks DNS only
nslookup web.mycompany.com 8.8.8.8   # asks this particular server
dig +short web.mycompany.com         # just the answer
dig +search web                      # dig ignores the search list unless you add +search
dig web.mycompany.com CNAME          # one record type
```

| Tool | Reads `/etc/hosts` | Uses `search` |
|---|:-:|:-:|
| `ping`, `curl`, `getent` | yes | yes |
| `nslookup` | **no** | yes |
| `dig` | **no** | only with `+search` |

So `ping test` can work while `nslookup test` fails: the name is only in `/etc/hosts`.

**Reading the error:**

| Message | Meaning | Look at |
|---|---|---|
| `Name or service not known`, `NXDOMAIN` | The server answered: no such name | Spelling, domain, search list |
| `Temporary failure in name resolution`, `no servers could be reached` | No usable answer from the server | `nameserver` address, is the server running, port 53 blocked |
| Name resolves, connection fails | DNS is fine | Routing, firewall, the application |

## 7. In a Pod

The kubelet writes the Pod's `/etc/resolv.conf`:

```bash
k exec <pod> -- cat /etc/resolv.conf
```

```text
nameserver 10.96.0.10
search default.svc.cluster.local svc.cluster.local cluster.local
options ndots:5
```

- `10.96.0.10` is the ClusterIP of the `kube-dns` Service, which is CoreDNS.
- The `search` list is why `curl http://web` finds a Service in the same namespace, and `web.dev` one in namespace `dev`.
- **`ndots:5` means outside names take a detour.** Looking up `db.mycompany.com` (two dots) asks for four names, in this order:

  ```text
  db.mycompany.com.default.svc.cluster.local
  db.mycompany.com.svc.cluster.local
  db.mycompany.com.cluster.local
  db.mycompany.com
  ```

  A **trailing dot** (`db.mycompany.com.`) marks the name as complete and sends only one query.
- For your own entries in a Pod's `/etc/hosts`, use `spec.hostAliases`; the kubelet manages that file. For another DNS setup, use `spec.dnsPolicy` and `spec.dnsConfig`.

**On the node,** CoreDNS forwards outside names to the servers in the node's own `resolv.conf`. If that file points at `127.0.0.53` (the `systemd-resolved` stub), CoreDNS would forward to itself in a loop. The fix is the kubelet setting `resolvConf: /run/systemd/resolve/resolv.conf`, which kubeadm sets by itself when it detects `systemd-resolved`.

## 8. Corrections to the slides

| Slide | Correct |
|---|---|
| CNAME row: one name on the left, two on the right | A CNAME points to exactly **one** name. Two aliases are two records, both pointing at `food.web-server` |
| `ping: unknown host db` | Current wording: `Name or service not known`, or `Temporary failure in name resolution` if there's no working server |
| `ping web` fails with `Temporary failure` when only the domain is missing | That's what you see when the server refuses or doesn't answer. A server that knows the name doesn't exist gives `Name or service not known` |
| `cat >> /etc/resolv.conf` | Often overwritten: the file is usually generated. Change it in netplan, NetworkManager or `resolved.conf` |

---

## Exam angle

- **Test DNS from a Pod, not from the node:** `k run t --rm -it --image=busybox:1.36 --restart=Never -- nslookup web.dev.svc.cluster.local`. Nodes don't use CoreDNS, so a Service name fails there even when all is well.
- **"What nameserver do Pods use?":** `k exec <pod> -- cat /etc/resolv.conf`, or `k get svc -n kube-system kube-dns`.
- **"Make `db.local` resolve to 10.0.0.5 in this Pod":** `spec.hostAliases`, not an edit inside the container.
- **Tell the two failures apart:** `NXDOMAIN` is a wrong name; a timeout is CoreDNS or the network.
- **Trap:** an old line in `/etc/hosts` on a node beats DNS. Check it when one node resolves a name differently.

## References

- [DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/) — the Pod's `resolv.conf`, "Pod's DNS Policy", "Pod's DNS Config"
- [Debugging DNS Resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/) — a test Pod, the check order, "Known issues" (`systemd-resolved`)
- [Adding entries to Pod /etc/hosts with HostAliases](https://kubernetes.io/docs/tasks/network/customize-hosts-file-for-pods/) — the YAML
