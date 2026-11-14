#!/usr/bin/env bash
# Creates the free, self-signed "Snapline Dev" code-signing identity in your login keychain.
# Signing every build with one stable identity keeps macOS's Screen Recording permission
# across rebuilds (ad-hoc signing resets it every time). Alternative: Keychain Access →
# Certificate Assistant → Create a Certificate…, Name "Snapline Dev", Self Signed Root,
# Code Signing.
set -euo pipefail
if security find-identity -p codesigning | grep -q '"Snapline Dev"'; then echo "Snapline Dev already exists"; exit 0; fi
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes -keyout "$T/key.pem" -out "$T/cert.pem" \
  -subj "/CN=Snapline Dev" -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" >/dev/null 2>&1
P=$(openssl rand -hex 12)
# Older PKCS#12 algorithms: the macOS keychain can't import the newer defaults.
openssl pkcs12 -export -inkey "$T/key.pem" -in "$T/cert.pem" -name "Snapline Dev" -out "$T/id.p12" \
  -passout "pass:$P" -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
security import "$T/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$P" -T /usr/bin/codesign
echo "Created the Snapline Dev signing identity."
