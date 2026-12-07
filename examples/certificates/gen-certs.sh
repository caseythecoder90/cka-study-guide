#!/usr/bin/env bash
# Builds a small Kubernetes-style PKI with openssl, the way a cluster is built by hand.
# Run in an empty directory next to apiserver-openssl.cnf. Practice only: kubeadm does all of this for you.
set -euo pipefail
CNF="$(dirname "$0")/apiserver-openssl.cnf"

# 1. The CA: key pair, then a self-signed certificate with CA:TRUE (req -x509 adds it)
openssl genrsa -out ca.key 2048
openssl req -x509 -new -key ca.key -subj "/CN=KUBERNETES-CA" -days 3650 -out ca.crt

# 2. A client certificate: CN = user name, O = group
client() {  # name CN O
  openssl genrsa -out "$1.key" 2048
  openssl req -new -key "$1.key" -subj "/CN=$2${3:+/O=$3}" -out "$1.csr"
  openssl x509 -req -in "$1.csr" -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 -out "$1.crt"
}
client admin              kube-admin                     system:masters
client scheduler          system:kube-scheduler
client controller-manager system:kube-controller-manager
client kube-proxy         system:kube-proxy
client node01-client      system:node:node01             system:nodes

# 3. The API server's serving certificate, with every name and IP clients use (SANs)
openssl genrsa -out apiserver.key 2048
openssl req -new -key apiserver.key -subj "/CN=kube-apiserver" -config "$CNF" -out apiserver.csr
openssl x509 -req -in apiserver.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 \
  -extfile "$CNF" -extensions v3_req -out apiserver.crt

# 4. Check
for c in *.crt; do printf '%-26s ' "$c"; openssl verify -CAfile ca.crt "$c" | cut -d' ' -f2; done
openssl x509 -in apiserver.crt -noout -ext subjectAltName
