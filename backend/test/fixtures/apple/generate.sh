#!/bin/sh
# Regenerates the TEST-ONLY certificate chain that imitates Apple's App Store signing chain
# (same extension OIDs the verifier checks). These keys sign nothing real; never trust them in production.
set -e
export MSYS_NO_PATHCONV=1 # Git Bash on Windows rewrites leading slashes in -subj
cd "$(dirname "$0")"
days=36500
for n in root inter leaf; do openssl ecparam -name prime256v1 -genkey -noout -out $n.key; done
openssl req -new -x509 -key root.key -subj "/C=US/O=StudyBuddy Test/CN=Test Apple Root CA" -days $days -config openssl.cnf -extensions root_ext -out root.pem
openssl req -new -key inter.key -subj "/C=US/O=StudyBuddy Test/CN=Test Apple Intermediate" -out inter.csr
openssl x509 -req -in inter.csr -CA root.pem -CAkey root.key -CAcreateserial -days $days -extfile openssl.cnf -extensions inter_ext -out inter.pem
openssl req -new -key leaf.key -subj "/C=US/O=StudyBuddy Test/CN=Test Prod ECC Mac App Store and iTunes Store Receipt Signing" -out leaf.csr
openssl x509 -req -in leaf.csr -CA inter.pem -CAkey inter.key -CAcreateserial -days $days -extfile openssl.cnf -extensions leaf_ext -out leaf.pem
# A second, unrelated chain to prove signatures from an untrusted root are refused.
openssl ecparam -name prime256v1 -genkey -noout -out evil.key
openssl req -new -x509 -key evil.key -subj "/CN=Evil Root" -days $days -config openssl.cnf -extensions root_ext -out evil-root.pem
rm -f *.csr *.srl
