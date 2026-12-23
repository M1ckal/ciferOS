#!/bin/sh
# A throwaway authority for tests: <folder>/ca.der is trusted by the test, server.pem claims to be CIFER Vault,
# wrong.pem is signed by the same authority for another name, self.pem by nobody.
set -eu; cd "$1"
ec() { openssl ecparam -name prime256v1 -genkey -noout -out "$1"; }
ec ca.key; openssl req -x509 -sha256 -new -key ca.key -days 30 -subj "/CN=ciferOS test authority" -out ca.pem 2>/dev/null; openssl x509 -in ca.pem -outform der -out ca.der
leaf() { ec $1.key; openssl req -sha256 -new -key $1.key -subj "/CN=$2" -out $1.csr 2>/dev/null
    printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' $2 > $1.ext
    openssl x509 -req -sha256 -in $1.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 30 -extfile $1.ext -out $1.pem 2>/dev/null; }
leaf server app.vault.cifer.network; leaf wrong elsewhere.example
ec self.key; printf '[req]\ndistinguished_name=d\nx509_extensions=e\n[d]\nCN=name\n[e]\nsubjectAltName=DNS:app.vault.cifer.network\nextendedKeyUsage=serverAuth\n' > self.cnf
openssl req -x509 -sha256 -new -key self.key -days 30 -subj "/CN=app.vault.cifer.network" -config self.cnf -out self.pem 2>/dev/null
