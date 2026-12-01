#!/usr/bin/env bash
# Creates a self-signed code signing certificate ("acta local") in the login keychain so the
# menu bar app keeps one identity across rebuilds: macOS ties the Microphone and System Audio
# Recording permissions to that identity. Free, valid only on this Mac, safe to run twice.
# Asks for your login password once, to trust the certificate for code signing.
set -euo pipefail

name="${ACTA_SIGN_IDENTITY:-acta local}"
keychain="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning "$keychain" | grep -q "\"$name\""; then
  echo "El certificado «${name}» ya existe."
  exit 0
fi
if security find-identity -p codesigning "$keychain" | grep -q "\"$name\""; then
  echo "Ya hay un certificado «${name}» pero no es de confianza (¿se canceló la contraseña?)." >&2
  echo "Bórralo en Acceso a Llaveros (Inicio de sesión → Mis certificados) y vuelve a ejecutar este script." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

# /usr/bin/openssl (LibreSSL) writes a PKCS#12 that `security import` accepts.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/cert.cnf" \
  -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
pass="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" \
  -name "$name" -passout "pass:$pass" -out "$work/cert.p12"
security import "$work/cert.p12" -k "$keychain" -P "$pass" -T /usr/bin/codesign >/dev/null
security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$work/cert.pem"

security find-identity -v -p codesigning "$keychain" | grep "\"$name\""
echo "Certificado «${name}» creado. Ahora: scripts/build-menubar.sh"
