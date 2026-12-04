#!/usr/bin/env bash
#
# ASR de seguridad/deteccion (Martin, sprint 3) · PKI del experimento.
#
# Copiado de solventa-infra/gateway/certs/gen.sh (sprint 2) y adaptado al
# experimento de antifraude: en vez de socio-a/b/c + intruso, emite UN atacante
# y TRES legitimos, que son los actores del escenario de calidad.
#
# NADA de lo que produce este script se versiona (.gitignore excluye
# *.key/*.crt/*.p12): las llaves son secretos y se regeneran con
#   bash infra-eda/despliegue/gateway/certs/gen-certs.sh
#
# El CN ES el id del socio: el gateway lo extrae del certificado y lo reinyecta
# como X-Socio-Id (ver nginx-antifraude.conf). Por eso el socioId que cuenta
# Antifraude es confiable: el socio no lo puede afirmar.
#
#   ca.key/ca.crt                 CA propia "Solventa-CA": el unico emisor que
#                                 el gateway acepta (ssl_client_certificate).
#   server.key/server.crt         certificado del gateway (CN=localhost, SAN
#                                 localhost/gateway/127.0.0.1). Por eso las
#                                 pruebas usan --resolve localhost:443:<IP>.
#   atacante.{key,crt}            socio C: su alcance es SOLO cotizaciones:leer,
#                                 asi que sondear /siniestros/poliza/* le da 403
#                                 FUERA_DE_ALCANCE y pedir cotizaciones de otro
#                                 socio le da 403 RECURSO_AJENO. Las dos vias
#                                 del patron de ataque con un solo certificado.
#   legitimo-{1,2,3}.{key,crt}    socios con alcance completo: son los 75 TPS
#                                 que NO se deben degradar.
#   intruso-ca.{key,crt}          OTRA CA, que el gateway no conoce.
#   intruso.{key,crt}             cliente bien formado firmado por esa otra CA:
#                                 se rechaza en el handshake TLS (10 s de video).
#
set -euo pipefail
cd "$(dirname "$0")"

DIAS=825

# Ids de socios.seed.json de ms-distribucion. El CN ES el id del socio.
ATACANTE=123e4567-e89b-12d3-a456-426614174003   # socio C · solo cotizaciones:leer
LEGITIMO_1=123e4567-e89b-12d3-a456-426614174001 # socio A · alcance completo
LEGITIMO_2=00000000-0000-4000-8000-000000000001 # Socio Carga 01
LEGITIMO_3=00000000-0000-4000-8000-000000000002 # Socio Carga 02

echo "==> limpiando certificados anteriores"
rm -f ./*.key ./*.crt ./*.csr ./*.srl ./*.ext

echo "==> CA Solventa-CA"
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$DIAS" \
  -keyout ca.key -out ca.crt -subj "/CN=Solventa-CA/O=Solventa"

echo "==> servidor CN=localhost (SAN: localhost, gateway, 127.0.0.1)"
cat > server.ext <<'EXT'
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost, DNS:gateway, IP:127.0.0.1
EXT
openssl req -newkey rsa:2048 -nodes -keyout server.key -out server.csr \
  -subj "/CN=localhost/O=Solventa"
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out server.crt -days "$DIAS" -sha256 -extfile server.ext

# Subject de un solo RDN para que $ssl_client_s_dn sea exactamente "CN=<uuid>"
# y el map de nginx sea trivial.
cat > cliente.ext <<'EXT'
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = clientAuth
EXT

emitir_cliente() {
  local nombre="$1" cn="$2"
  echo "==> cliente $nombre (CN=$cn)"
  openssl req -newkey rsa:2048 -nodes -keyout "$nombre.key" -out "$nombre.csr" \
    -subj "/CN=$cn"
  openssl x509 -req -in "$nombre.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out "$nombre.crt" -days "$DIAS" -sha256 -extfile cliente.ext
}

emitir_cliente atacante   "$ATACANTE"
emitir_cliente legitimo-1 "$LEGITIMO_1"
emitir_cliente legitimo-2 "$LEGITIMO_2"
emitir_cliente legitimo-3 "$LEGITIMO_3"

echo "==> CA del intruso (Intruso-CA) + cliente intruso"
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$DIAS" \
  -keyout intruso-ca.key -out intruso-ca.crt -subj "/CN=Intruso-CA/O=Intruso"
openssl req -newkey rsa:2048 -nodes -keyout intruso.key -out intruso.csr \
  -subj "/CN=$LEGITIMO_1"
openssl x509 -req -in intruso.csr -CA intruso-ca.crt -CAkey intruso-ca.key \
  -CAcreateserial -out intruso.crt -days "$DIAS" -sha256 -extfile cliente.ext

rm -f ./*.csr ./*.ext

echo
echo "Listo. CN de cada certificado:"
for c in atacante legitimo-1 legitimo-2 legitimo-3 intruso; do
  printf '  %-12s %s\n' "$c" "$(openssl x509 -noout -subject -in $c.crt)"
done
echo
echo "Al gateway (CA + servidor):"
echo "  scp -i ~/.ssh/labsuser.pem ca.crt server.crt server.key ec2-user@<IP>:/opt/solventa/certs/"
echo
echo "Prueba (desde el portatil, con la IP publica de la EC2):"
echo "  curl --cacert ca.crt --cert legitimo-1.crt --key legitimo-1.key \\"
echo "       --resolve localhost:443:<IP> https://localhost/health"
