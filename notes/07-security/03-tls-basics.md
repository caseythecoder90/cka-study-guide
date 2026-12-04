# 03 — TLS Basics: Encryption, Keys and Certificates

Kubernetes secures every connection between its components with TLS certificates, and creates users with them. This chapter builds the background from zero: why encryption needs two kinds of keys, what a certificate proves, and why anyone trusts it. The next chapters apply it to a cluster.

The running example: a user logs in to their bank at `my-bank.com`, and an attacker can read every packet on the network.

---

## 1. Symmetric encryption: one key

Without encryption, the password crosses the network as plain text and the attacker reads it.

**Symmetric encryption** uses **one key** to encrypt and to decrypt. It's fast, and it's what protects the actual data of every HTTPS connection (AES, ChaCha20).

The problem is **sharing the key**: the server needs the same key to decrypt. If the user sends it over the network, the attacker copies it too and decrypts everything.

So the real question is: **how do two parties agree on a secret key over a network someone is watching?**

## 2. Asymmetric encryption: a key pair

**Asymmetric encryption** uses **two mathematically linked keys**:

| Key | Who has it | Analogy from the course |
|---|---|---|
| **Private key** | Only the owner. Never shared, never sent | The key |
| **Public key** | Anyone; it's handed out freely | An open padlock anyone can snap shut |

The pair can do two different jobs, and keeping them apart is what makes TLS understandable:

| Job | How | Proves / achieves |
|---|---|---|
| **Encrypt for the owner** | Anyone locks data with the **public** key; only the **private** key opens it | Secrecy: only the owner can read it |
| **Sign** | The owner makes a signature over some data with the **private** key; anyone checks it with the **public** key | Identity and integrity: only the owner could have made it, and the data wasn't changed |

The course's closing remark ("you can encrypt with either key") is the second job, badly named. Nobody "encrypts with the private key" to keep a secret, because everyone has the public key. They **sign**.

Asymmetric operations are slow, so they're used only to set up a connection. The data itself is always encrypted with a symmetric key.

## 3. SSH: key pairs for logging in

```bash
ssh-keygen -t ed25519              # ~/.ssh/id_ed25519 (private) + id_ed25519.pub (public)
ssh-copy-id user1@server1          # appends the .pub to the server's ~/.ssh/authorized_keys
ssh -i ~/.ssh/id_ed25519 user1@server1
```

The public key goes on every server you want to reach; the private key stays on your laptop. When you log in, the server sends data unique to this session, your client **signs** it with your private key, and the server checks the signature against `authorized_keys`. Your private key never leaves your machine. More users means more lines in `authorized_keys`, one per person's public key.

The course uses `ssh-keygen` with the RSA default (`id_rsa`). Ed25519 is the modern default: shorter keys, faster, and just as secure.

## 4. Getting a symmetric key to the server safely

**The course's version (RSA key transport, TLS 1.2 and earlier):**

1. The server creates a key pair and sends its **public key** to the browser. The attacker copies it too.
2. The browser makes a random symmetric key, locks it with the server's public key and sends it.
3. Only the server's private key can unlock it. The attacker has the locked message and the public key, and neither helps.
4. Both sides now share the symmetric key and use it for everything else.

This explains *why* asymmetric keys solve the sharing problem. But **TLS 1.3, which browsers use today, removed this method.** If an attacker records traffic and steals the server's private key years later, they can unlock every recorded session key.

### Diffie-Hellman: agreeing on a key without ever sending it

TLS 1.3 uses **Diffie-Hellman (DH) key exchange** instead. Its trick is different from "lock the key and send it": the key is **never sent at all**. Each side keeps one secret number, they exchange values derived from those secrets, and each side **computes** the same key on its own.

**The paint analogy.** Mixing paint is easy; un-mixing it is practically impossible.

1. Browser and server agree, in the open, on a common colour: yellow.
2. Each picks a **secret** colour and never reveals it: the browser red, the server blue.
3. Each mixes its secret into the yellow and sends the mixture: the browser sends orange (yellow + red), the server sends green (yellow + blue). The attacker sees yellow, orange and green.
4. Each adds its **own secret** to the mixture it received: the browser adds red to green, the server adds blue to orange. Both end up with **yellow + red + blue**, the same brown.
5. The attacker has yellow, orange and green. Mixing those gives the wrong colour (too much yellow), and separating red out of orange is the impossible un-mixing step.

**The same thing with real numbers.** The "mixing" is modular exponentiation: `g^secret mod p` ("mod p" means the remainder after dividing by `p`). It's easy to compute forwards, but going backwards (finding the secret from the result) is the **discrete logarithm problem**, which nobody can solve for large numbers. With toy numbers, `p = 23` and `g = 5`:

| Step | Browser | On the network (the attacker sees all of it) | Server |
|---|---|---|---|
| 1. Public parameters | | `p = 23`, `g = 5` | |
| 2. Pick a secret | `a = 6` (never sent) | | `b = 15` (never sent) |
| 3. Compute and send a public value | `A = 5^6 mod 23 = 8` | `A = 8` → · ← `B = 19` | `B = 5^15 mod 23 = 19` |
| 4. Combine the other's value with your own secret | `19^6 mod 23 = 2` | | `8^15 mod 23 = 2` |

Both get **2** because `(g^b)^a = (g^a)^b = g^(a·b)`: each side applies its own secret to the other's result, so both reach `g` raised to `a × b`. The attacker knows `p`, `g`, `A` and `B`, but to compute the key needs `a` or `b`, which means solving `5^a mod 23 = 8` for `a`. With 23 that's trivial by trial; with real sizes it's hopeless.

**What real TLS uses:**
- **Elliptic-curve Diffie-Hellman (ECDHE), usually X25519.** Same idea, different maths: multiplying a point on a curve instead of raising numbers to a power. Much smaller numbers give the same strength (32-byte values).
- **The shared number isn't used directly.** Both sides feed it into a key derivation function to produce the actual session keys (one per direction), then switch to fast symmetric encryption (AES-GCM or ChaCha20-Poly1305).
- **Modern browsers add a post-quantum algorithm** (ML-KEM, combined with X25519 as "X25519MLKEM768"), so recorded traffic stays safe even against future quantum computers.

**Why the secrets are temporary (the "E" in ECDHE, ephemeral).** A new secret is generated for every connection and deleted afterwards. Nothing stored on the server can recreate an old session key, so stealing the server's private key later reveals no recorded traffic. This is **forward secrecy**, and it's why TLS 1.3 dropped RSA key transport.

**What Diffie-Hellman doesn't do: prove who you're talking to.** On its own, DH happily agrees on a key with whoever answers, including an attacker in the middle doing a separate exchange with each side. That's where the server's certificate and private key come in: the server **signs** the handshake, including its DH value `B`, with its private key, and the browser checks the signature against the certificate. An attacker can't produce that signature for `my-bank.com` without the bank's private key. So in TLS 1.3:

- **Diffie-Hellman** provides the secret session key.
- **The certificate + signature** proves the key was agreed with the real server.

![TLS 1.3 handshake, simplified. 1: the browser says hello with its ciphers and its half of the key exchange. 2: the server replies with its half, its certificate and the intermediate CA's, and a signature over the handshake made with its private key. 3: the browser checks the certificate chains to a trusted root, lists my-bank.com in its Subject Alternative Names, and isn't expired. 4: it checks the signature with the certificate's public key. 5: both sides compute the same session key from the two halves; the key never crosses the network. 6 and 7: login and responses travel encrypted with the session key](./diagrams/01-tls-handshake.svg)

## 5. The impersonation problem, and certificates

Encryption alone isn't enough. The attacker builds a copy of the bank's site, generates their own key pair, and redirects the user's traffic to their server (with a poisoned DNS entry or a rogue Wi-Fi hotspot). The connection is perfectly encrypted, **to the attacker**. The user types their password, and it's gone.

The browser needs to know **whose** public key it received. That's what a **certificate** is: a public key bundled with an identity, and **signed by someone the browser trusts**.

```bash
openssl x509 -in my-bank.crt -text -noout
```

| Field | Meaning |
|---|---|
| `Subject: CN=my-bank.com` | Who the certificate is for (Common Name) |
| `X509v3 Subject Alternative Name: DNS:my-bank.com, DNS:www.my-bank.com` | **Every name the certificate is valid for.** Browsers check the URL against this list and ignore the CN |
| `Subject Public Key Info` | The owner's public key |
| `Issuer: CN=...` | Who signed it |
| `Validity: Not Before / Not After` | When it's valid |
| `Signature Algorithm` + signature | The issuer's signature over all of the above |

Anyone can create a certificate that says `CN=my-bank.com`. What matters is **who signed it**. If the creator signed it with their own key, it's **self-signed**, and the browser has no reason to believe it: it shows "Your connection is not private".

## 6. Certificate authorities: why the attacker can't get a valid one

A **certificate authority (CA)** is an organization browsers trust to sign certificates: DigiCert, GlobalSign, Sectigo, and the free, automated Let's Encrypt. The process:

1. Create a private key and a **certificate signing request (CSR)**: your public key plus the names you want, signed with your private key (proving you hold it).
2. The CA **verifies you control the domain**.
3. The CA signs a certificate with **its** private key and sends it back.

**Why the attacker fails at step 2.** A CSR for `my-bank.com` is easy to make: the information isn't the problem. The CA asks for proof of **control of the domain**, and the attacker can't give it:

| Validation method | The CA asks you to | Why the attacker can't |
|---|---|---|
| HTTP | Serve a random token at `http://my-bank.com/.well-known/...` | The real `my-bank.com` servers aren't theirs |
| DNS | Publish a random token as a TXT record in `my-bank.com`'s DNS | They can't edit the bank's DNS |
| Email | Click a link sent to `admin@my-bank.com` or the domain's registered contact | They can't read the bank's mail |

Higher levels of certificate (organization validation) also check the company's legal identity. And every certificate a public CA issues is published in public **Certificate Transparency** logs, so a wrongly issued one for `my-bank.com` would be spotted.

**How the browser knows the CA is real.** It doesn't take the CA's word for it either. Your operating system and browser ship with a **root store**: the public keys (root certificates) of a few hundred vetted CAs. You can see them in your browser's certificate settings. In practice the chain has three links:

```text
Root CA            in the browser's root store; its private key is kept offline
 └─ Intermediate CA   signed by the root; signs the day-to-day certificates
     └─ my-bank.com     signed by the intermediate; sent by the server
```

The server sends its certificate plus the intermediate. The browser checks each signature up the chain until it reaches a root it already has. A fake CA's root isn't in the store, so the chain stops at a stranger, and the browser refuses.

Public certificates are short-lived: currently at most 200 days, shrinking to 47 days by 2029. Renewal is automated (Let's Encrypt with ACME clients, or cert-manager in Kubernetes).

## 7. Private CAs

Public CAs only sign names on the public internet. For internal services (`payroll.corp.internal`, or microservices talking to each other) you run your **own CA**: create a CA key pair, sign your services' certificates with it, and install the CA's certificate as trusted on every client.

That's exactly what Kubernetes does. `kubeadm` creates a cluster CA (`/etc/kubernetes/pki/ca.crt` and `ca.key`) and signs every component's certificate with it. Inside a cluster, **cert-manager** issues certificates from a private (or public) CA, and service meshes such as Istio and Linkerd give every Pod a certificate automatically for encrypted, authenticated service-to-service traffic.

## 8. Client certificates and mutual TLS

So far only the **server** proved who it is. The bank then checks the **user** with a password.

With **client certificates**, the client also presents a certificate signed by a CA the server trusts, and proves it holds the matching private key. When both sides do this, it's **mutual TLS (mTLS)**. Websites rarely use it, but Kubernetes uses it everywhere: `kubectl`, the kubelets, the scheduler and the controller manager all authenticate to the API server with client certificates. The certificate's `CN` becomes the **user name** and `O` the **group** ([02](02-authentication.md)).

## 9. Who holds which key (PKI)

**Public key infrastructure (PKI)** is the whole system: the CAs, the key pairs, the certificates, and the process of issuing, distributing and renewing them.

| Party | Has | Uses it to |
|---|---|---|
| Admin | SSH key pair | Log in to servers |
| Server | Key pair + certificate signed by a CA (**serving certificate**) | Prove its identity to clients |
| CA | Key pair (root and intermediates) | Sign certificates |
| Client (browser) | The CAs' root certificates; for mTLS, its own key pair + **client certificate** | Verify servers; prove its own identity |
| Both, per connection | A temporary **symmetric session key** | Encrypt the data |

## 10. File names and formats

| Usually named | Contains |
|---|---|
| `server.crt`, `server.pem`, `client.crt` | A certificate (with the public key inside) |
| `server.key`, `server-key.pem`, `client.key` | A **private key**: keep it secret |
| `*.csr` | A certificate signing request |

The rule of thumb: **`key` in the name means private key**. `.pem` only says the encoding (base64 text), not what's inside, so check the first line:

```text
-----BEGIN CERTIFICATE-----              a certificate
-----BEGIN PRIVATE KEY-----              a private key (also: BEGIN RSA PRIVATE KEY, BEGIN EC PRIVATE KEY)
-----BEGIN PUBLIC KEY-----               a public key on its own
-----BEGIN CERTIFICATE REQUEST-----      a CSR
```

## 11. The openssl commands

```bash
# key pair
openssl genrsa -out my-bank.key 2048                    # private key (the course uses 1024: too weak)
openssl rsa -in my-bank.key -pubout -out my-bank.pub    # its public key

# CSR: public key + requested name, signed with the private key
openssl req -new -key my-bank.key -out my-bank.csr \
  -subj "/CN=my-bank.com" -addext "subjectAltName=DNS:my-bank.com,DNS:www.my-bank.com"
openssl req -in my-bank.csr -noout -text                # check before sending

# a private CA, and signing with it
openssl genrsa -out ca.key 2048
openssl req -x509 -new -key ca.key -subj "/CN=MY-CA" -days 3650 -out ca.crt     # self-signed CA
openssl x509 -req -in my-bank.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -days 365 -copy_extensions copy -out my-bank.crt

# inspect and verify
openssl x509 -in my-bank.crt -noout -text               # every field
openssl x509 -in my-bank.crt -noout -subject -issuer -enddate
openssl verify -CAfile ca.crt my-bank.crt               # my-bank.crt: OK
openssl s_client -connect my-bank.com:443 -showcerts    # what a live server sends
```

`-copy_extensions` (OpenSSL 3.0+) carries the CSR's Subject Alternative Names into the certificate; without it they're dropped.

---

## Exam angle

- The exam doesn't ask about encryption theory, but every certificate task depends on it: reading a certificate, finding which CA signed it, why a component rejects another's certificate.
- **The command you'll use most:** `openssl x509 -in <file>.crt -text -noout`. Look at Subject (CN, O), Issuer, Validity and Subject Alternative Names.
- **Common certificate failures:** expired (`Not After`), signed by the wrong CA (Issuer doesn't match the CA the other side trusts), or the name or IP used to connect missing from the SANs.
- **Don't mix up the files:** a `.key` is private; passing a key where a certificate is expected (or the reverse) is a frequent typo in manifests.

## References

- [Certificates](https://kubernetes.io/docs/tasks/administer-cluster/certificates/) — "openssl": the commands to create a CA, a key, a CSR and a signed certificate, with the config for SANs
- [PKI certificates and requirements](https://kubernetes.io/docs/setup/best-practices/certificates/) — every certificate a cluster needs (next chapter)
- [openssl-req](https://docs.openssl.org/3.0/man1/openssl-req/) and [openssl-x509](https://docs.openssl.org/3.0/man1/openssl-x509/) — every flag used above
