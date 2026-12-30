#!/usr/bin/env bash
# One-time: .env, laboratory PKI, Suricata host config. Run as your normal user.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -f .env ]]; then
  cp .env.example .env
  sed -i "s|^DJANGO_SECRET_KEY=.*|DJANGO_SECRET_KEY=$(openssl rand -hex 32)|;
          s|^LAB_ADMIN_PASSWORD=.*|LAB_ADMIN_PASSWORD=$(openssl rand -hex 12)|;
          s|^DOCKER_GID=.*|DOCKER_GID=$(stat -c %g /var/run/docker.sock)|" .env
  chmod 600 .env
fi
mkdir -p secrets/tls && cd secrets/tls
if [[ ! -f ca.crt ]]; then
  openssl req -x509 -newkey rsa:4096 -nodes -days 365 -sha256 -keyout ca.key -out ca.crt \
    -subj "/O=Telecom Lab/CN=Telecom Lab Root CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
  openssl req -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj "/O=Telecom Lab/CN=telecom-lab.local"
  printf '%s\n' "basicConstraints=CA:FALSE" "keyUsage=critical,digitalSignature,keyEncipherment" \
    "extendedKeyUsage=serverAuth" "subjectAltName=IP:10.20.6.20,DNS:telecom-lab.local,DNS:localhost" > server.ext
  openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 180 -sha256 -extfile server.ext -out server.crt
  chmod 600 ca.key server.key
fi
openssl verify -CAfile ca.crt server.crt
cd ../..
if [[ ! -f /etc/suricata/suricata.yaml ]]; then
  echo "Installing Suricata 8.0 default config on the host (sudo)"
  sudo mkdir -p /etc/suricata
  docker run --rm --entrypoint cat jasonish/suricata:8.0 /etc/suricata/suricata.yaml | sudo tee /etc/suricata/suricata.yaml >/dev/null
fi
