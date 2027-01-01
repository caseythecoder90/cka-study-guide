# 11 — DNS in the Cluster

CoreDNS answers names for everything in the cluster ([03](03-coredns-basics.md) covers the server itself). This chapter is about **which names exist** and which form to use from where.

---

## 1. The name of a Service

```text
web-service . apps      . svc  . cluster.local
Service       namespace   type   cluster domain
```

Every Service gets this name when it's created. How much of it you need depends on where you ask from:

| Name | From a Pod in `apps` | From a Pod in `default` |
|---|---|---|
| `web-service` | Works | **Fails** |
| `web-service.apps` | Works | Works |
| `web-service.apps.svc` | Works | Works |
| `web-service.apps.svc.cluster.local` | Works | Works |

Think of first names: at home "Mark" is enough, elsewhere you need the surname. The namespace is the surname.

**Why short names work at all:** CoreDNS only knows the full name. The Pod's `/etc/resolv.conf` has a `search` list, and each ending is tried in turn ([02](02-dns-basics.md#7-in-a-pod)). For a Pod in `default`:

| You type | The search list makes it | Result |
|---|---|---|
| `web-service` | `web-service.default.svc.cluster.local` | No such Service |
| `web-service.apps` | `web-service.apps.svc.cluster.local` | Found |

## 2. All the names

![A tree of names. cluster.local has two branches, svc and pod. Under svc, in the namespace apps: web-service, which gives its ClusterIP 10.107.37.188, and the headless Service db, which gives its Pods' addresses 10.244.1.7 and 10.244.2.8. Under db is db-0, which gives one Pod, 10.244.1.7. Under pod, in the namespace apps: 10-244-2-5, which gives 10.244.2.5](./diagrams/11-dns-name-tree.svg)

Read a name from the bottom up: `db-0` → `db` → `apps` → `svc` → `cluster.local`.

| Object | Name | Answer |
|---|---|---|
| Service | `web-service.apps.svc.cluster.local` | Its ClusterIP |
| Headless Service (`clusterIP: None`) | `db.apps.svc.cluster.local` | The addresses of **all its ready Pods** |
| One Pod of a StatefulSet | `db-0.db.apps.svc.cluster.local` | That Pod's address |
| `ExternalName` Service | `ext.apps.svc.cluster.local` | Another name (CNAME) |
| Named port of a Service | `_http._tcp.web-service.apps.svc.cluster.local` | SRV record: port and host name |
| Any Pod | `10-244-2-5.apps.pod.cluster.local` | `10.244.2.5` |

**A Pod's own name is not in DNS.** `web.apps` or `web.apps.pod.cluster.local` don't exist for a Pod `web`. Put a Service in front of it.

**The Pod record is only its IP written with dashes.** With kubeadm's setting `pods insecure`, CoreDNS doesn't check whether such a Pod exists: `9-9-9-9.apps.pod.cluster.local` answers `9.9.9.9`. You need the IP to build the name, so it's rarely useful, but tasks do ask for it.

To give a single Pod a real name, set `hostname` and `subdomain` in its spec, where `subdomain` is the name of a headless Service that selects it. StatefulSets do this for you.

## 3. Test a name

```bash
k run t --rm -it --image=busybox:1.28 --restart=Never -- nslookup web-service.apps
k run t -n apps --rm -it --image=busybox:1.28 --restart=Never -- nslookup web-service     # as a Pod in apps
k exec <pod> -- cat /etc/resolv.conf                      # which server, which search list
k run t --rm -it --image=busybox:1.28 --restart=Never -- \
  nslookup 10-244-2-5.apps.pod.cluster.local              # a Pod record
```

- **Use `busybox:1.28` for `nslookup`.** In newer ones, such as 1.36, `nslookup web-service.apps` reports `NXDOMAIN` although the name works for applications. The full name works in both.
- **`-n` matters:** the test Pod's namespace decides its search list.
- **Nodes don't use cluster DNS.** `curl http://web-service.apps` on a node fails, while the ClusterIP works. From a node, ask CoreDNS directly: `nslookup web-service.apps.svc.cluster.local 10.96.0.10`.

Save an answer to a file, as tasks often ask:

```bash
k run t --rm -i --image=busybox:1.28 --restart=Never -- nslookup web-service.apps > /root/dns.txt
```

Open the file afterwards: `kubectl` may add its `pod "t" deleted` line.

## 4. Troubleshooting

| Symptom | Cause |
|---|---|
| Works as `svc.namespace`, not as `svc` | The client is in another namespace |
| The full name fails too, others work | Typo, or the Service doesn't exist: `k get svc -A \| grep <name>` |
| No name works, not even `kubernetes.default` | CoreDNS: Pods running? Does `kube-dns` have endpoints? ([03](03-coredns-basics.md#4-commands)) |
| Name resolves, connection fails | Not DNS: endpoints or `targetPort` ([10](10-service-networking.md#6-troubleshooting-a-service)) |
| Names fail only from some Pods | An egress NetworkPolicy without port 53, or `dnsPolicy` |
| A headless Service gives no addresses | No Pod is ready, or the selector matches none |

`kubernetes.default` is the best first test: that Service always exists.

**`dnsPolicy`** decides what the kubelet writes into the Pod's `resolv.conf`:

| Value | Pod uses |
|---|---|
| `ClusterFirst` (**the default**) | Cluster DNS |
| `Default` | The node's DNS. In spite of its name, not the default |
| `ClusterFirstWithHostNet` | Cluster DNS, for Pods with `hostNetwork: true`. Without it they get the node's |
| `None` | Only what's in `dnsConfig` |

## 5. Corrections to the slides

| Slide | Correct |
|---|---|
| `curl http://web-service` from `default` gets an answer although the Service is in `apps` | Fails: `Could not resolve host`. It needs `web-service.apps` |
| The `curl http://web-service.apps` terminal is drawn under `apps` | It's the command to run from the **other** namespace, `default` |
| The table lists `web-service` as the hostname | CoreDNS has only the full name. The short forms come from the Pod's search list |
| "Kube DNS" | The server is CoreDNS. `kube-dns` is still the name of its Service |

---

## Exam angle

- **"Connect to a Service in another namespace":** `<service>.<namespace>`. A common fix-it task: an application whose database host lacks the namespace.
- **"Write the DNS records of this Service and Pod to a file":** `nslookup` from a temporary Pod. For the Pod, replace the dots in its IP with dashes: `<ip-with-dashes>.<namespace>.pod.cluster.local`.
- **Full Service name, by heart:** `<service>.<namespace>.svc.cluster.local`.
- **Trap:** believing an `NXDOMAIN` from a newer `busybox`. Try the full name before you touch CoreDNS.
- **Trap:** testing a name on the node, or from a Pod in another namespace than the application's.

## References

- [DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/) — every record type, `hostname` and `subdomain`, "Pod's DNS Policy"
- [Debugging DNS Resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/) — a test Pod to copy, and the order of checks

## Related notes

- CKAD: [Headless Services](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/08-state-persistance/07-headless-services.md) — per-Pod names for StatefulSets
- CKAD: [Namespaces](https://github.com/caseythecoder90/ckad-exam-prep/blob/main/notes/01-core-concepts/07-namespaces.md) — names across namespaces
