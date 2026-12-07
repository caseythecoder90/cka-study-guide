# 07 — Certificates API: Workflow

Signing every user's CSR by hand means logging in to the machine that holds `ca.key` each time, and again every time a certificate expires. The **Certificates API** moves this into Kubernetes: a CSR becomes an API object, an admin approves it with `kubectl`, and the cluster signs it. This is how you create a user on the exam.

---

## 1. Where the CA is

The CA is just two files, `ca.crt` and `ca.key` ([05](05-generating-certificates.md)). Whoever can read `ca.key` can create any user with any privileges, so the files must live somewhere safe, and that machine becomes the "CA server". kubeadm puts them on the control plane node (`/etc/kubernetes/pki/`), so the control plane node **is** the CA server.

The **kube-controller-manager** does the signing. Two of its controllers handle CSRs:

| Controller | Does |
|---|---|
| `csrapproving` | Automatically approves the kinds of requests that are safe to approve (kubelet client certificates during node bootstrapping). **Never** a user's request |
| `csrsigning` | Signs every **approved** request, with the CA files given in its flags |

```bash
grep cluster-signing /etc/kubernetes/manifests/kube-controller-manager.yaml
#   --cluster-signing-cert-file=/etc/kubernetes/pki/ca.crt
#   --cluster-signing-key-file=/etc/kubernetes/pki/ca.key
```

## 2. The workflow

![Six steps left to right. 1: the user creates jane.key with openssl genrsa and jane.csr with openssl req, CN=jane and O=group. 2: an admin creates a CertificateSigningRequest whose request is the base64 of jane.csr and whose signerName is kube-apiserver-client. 3: it is Pending, seen with k get csr. 4: Approved with k certificate approve jane. 5: Issued: the kube-controller-manager signs it with pki/ca.key into status.certificate. 6: the user gets jane.crt with jsonpath and base64 -d, then a kubeconfig and RBAC](./diagrams/04-csr-lifecycle.svg)

**1. The user creates a key and a CSR.** The key never leaves their machine.

```bash
openssl genrsa -out jane.key 2048
openssl req -new -key jane.key -subj "/CN=jane/O=dev-team" -out jane.csr
```

The certificate's identity comes from **this** `-subj`: CN becomes the user name, O the group ([05](05-generating-certificates.md)). Nothing in the Kubernetes object can change it later.

**2. Create the CertificateSigningRequest object.** There's no `kubectl create csr` generator, so write the YAML. The CSR goes in `request` as **one line of base64**:

```bash
cat <<EOF | k apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: jane
spec:
  request: $(base64 -w0 jane.csr)
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 86400
  usages:
  - client auth
EOF
```

| Field | Meaning |
|---|---|
| `request` | The PEM CSR, base64-encoded on a single line |
| `signerName` | Which signer should sign it. `kubernetes.io/kube-apiserver-client` = a client certificate the API server will accept |
| `usages` | Must include `client auth` for this signer; only `digital signature` and `key encipherment` may be added |
| `expirationSeconds` | Requested lifetime. Minimum 600 (10 minutes); can only be shorter than the controller manager's `--cluster-signing-duration` (default 1 year) |

**3. Review.**

```bash
k get csr                     # CONDITION: Pending
k get csr jane -o yaml        # spec.username = who submitted it, not who it's for
```

Check what you're signing before you approve it: decode the request and read its subject.

```bash
k get csr jane -o jsonpath='{.spec.request}' | base64 -d | openssl req -noout -subject
```

**4. Approve (or deny).**

```bash
k certificate approve jane    # CONDITION: Approved,Issued
k certificate deny jane       # refuse it
```

**5. Extract the certificate** (base64 in `status.certificate`):

```bash
k get csr jane -o jsonpath='{.status.certificate}' | base64 -d > jane.crt
openssl x509 -in jane.crt -noout -subject -issuer -enddate
```

**6. Give the user access.** The certificate only proves who they are; RBAC decides what they may do. Then add the credentials to a kubeconfig:

```bash
k create role developer --verb=get,list,create --resource=pods -n dev
k create rolebinding jane-developer --role=developer --user=jane -n dev

k config set-credentials jane --client-key=jane.key --client-certificate=jane.crt --embed-certs=true
k config set-context jane --cluster=kubernetes --user=jane
k --context jane auth whoami
k auth can-i list pods -n dev --as jane
```

## 3. Signers worth knowing

| `signerName` | Issues | Auto-approved? |
|---|---|---|
| `kubernetes.io/kube-apiserver-client` | Client certificates for users | **Never**: an admin approves |
| `kubernetes.io/kube-apiserver-client-kubelet` | kubelet client certificates (`system:node:<name>`) | Yes, by `csrapproving`, during node bootstrapping |
| `kubernetes.io/kubelet-serving` | kubelet serving certificates (port 10250) | Never |

When you add a node with `kubeadm join`, a `kube-apiserver-client-kubelet` CSR appears and is approved and issued within seconds; that's this API at work.

## 4. Corrections to the slides

| Slide | Correct |
|---|---|
| `signerName: Kubernetes.io/kube-apisercer-client` | `kubernetes.io/kube-apiserver-client` (lowercase, and "apiserver"). The capital K is rejected as an invalid name; a lowercase typo is accepted, but **nothing ever signs it**: the CSR is approved and never issued |
| `usages: - clent auth` | `client auth` |
| `cat jane.csr \| base64` | `base64 -w0 jane.csr` (or `cat jane.csr \| base64 \| tr -d "\n"`). Plain `base64` wraps lines every 76 characters, which breaks the YAML |
| Object named `jane-csr`, then `kubectl get csr jane` and `certificate approve jane` | Use the same name throughout: whatever `metadata.name` says |
| The decoded CSR shows `usages: server auth` and `groups: system:masters` | An old example. For `kube-apiserver-client`, `server auth` is rejected. `spec.groups` and `spec.username` describe **who submitted** the request (here the admin), not the user being certified |

Approved, denied and failed CSR objects are deleted automatically after **1 hour**, pending ones after **24 hours**. Extract the certificate soon after approving.

---

## Exam angle

- **"Create a CSR for user X from `/root/x.csr`, approve it, give X access to Y":** the docs page below has the YAML. `request: $(base64 -w0 file.csr)`, `signerName: kubernetes.io/kube-apiserver-client`, `usages: [client auth]`, then `k certificate approve`, then a Role and RoleBinding.
- **"A CSR is pending, approve or deny it"** (often one legitimate and one suspicious): decode `spec.request` and check its subject before approving. A request asking for `O=system:masters` should be denied.
- **Verify:** `k get csr` shows `Approved,Issued`; `k auth can-i ... --as X`.
- **Traps:** wrapped base64; a typo in `signerName` (approved but never issued); forgetting the RBAC part, so the user authenticates and is then forbidden.

## References

- [Issue a certificate for a Kubernetes API client using a CertificateSigningRequest](https://kubernetes.io/docs/tasks/tls/certificate-issue-client-csr/) — the full exam workflow: openssl, the CSR manifest, approve, export, kubeconfig
- [Certificates and Certificate Signing Requests](https://kubernetes.io/docs/reference/access-authn-authz/certificate-signing-requests/) — "Kubernetes signers" (permitted usages and auto-approval per signer), "Request signing process"
- [kubectl certificate](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_certificate/) — `approve`, `deny`
