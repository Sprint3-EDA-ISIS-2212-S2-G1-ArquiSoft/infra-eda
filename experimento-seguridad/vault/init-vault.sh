#!/bin/sh
# Inicializa HashiCorp Vault para el experimento de seguridad (ASR Charlie):
#  1) Habilita KV v2 en secret/ (Token Vault PII y Pagos PCI)
#  2) Habilita Transit Engine y crea la llave AES-256-GCM96 "solventa-pagos"
#  3) Crea 3 politicas estrictas de minimo privilegio:
#       - siniestros-policy:       SOLO crear/escribir tokens y transit/encrypt
#       - terceros-pci-policy:     SOLO leer tokens y transit/decrypt
#       - auditoria-denied-policy: DENY explicito sobre secret/* y transit/*
#  4) Crea tokens de servicio ligados a cada politica.
set -eu

export VAULT_ADDR="${VAULT_ADDR:-http://vault:8200}"
export VAULT_TOKEN="${VAULT_ROOT_TOKEN:-solventa-root-dev}"

TOKEN_SINIESTROS="${VAULT_TOKEN_SINIESTROS:-hvs.solventa-siniestros-enc}"
TOKEN_TERCEROS="${VAULT_TOKEN_TERCEROS:-hvs.solventa-terceros-pci}"
TOKEN_AUDITORIA="${VAULT_TOKEN_AUDITORIA:-hvs.solventa-auditoria-denied}"

echo "Esperando a Vault en $VAULT_ADDR ..."
for i in $(seq 1 30); do
  if vault status >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

# 1) Motores KV v2 y Transit (idempotente)
vault secrets enable -path=secret kv-v2 2>/dev/null || true
vault secrets enable transit 2>/dev/null || true
vault write -f transit/keys/solventa-pagos type=aes256-gcm96 >/dev/null

# 2) Politica de ms-siniestros: SOLO tokenizar (create/update) y cifrar (encrypt)
vault policy write siniestros-policy - <<'HCL'
path "secret/data/pii/*" {
  capabilities = ["create", "update"]
}
path "secret/data/pagos/*" {
  capabilities = ["create", "update"]
}
path "transit/encrypt/solventa-pagos" {
  capabilities = ["update"]
}
path "transit/decrypt/*" {
  capabilities = ["deny"]
}
HCL

# 3) Politica de ms-terceros (PCI): SOLO leer tokens y descifrar (decrypt)
vault policy write terceros-pci-policy - <<'HCL'
path "secret/data/pii/*" {
  capabilities = ["read"]
}
path "secret/data/pagos/*" {
  capabilities = ["read"]
}
path "transit/decrypt/solventa-pagos" {
  capabilities = ["update"]
}
path "transit/encrypt/*" {
  capabilities = ["deny"]
}
HCL

# 4) Politica de ms-auditoria (sin privilegios sobre secretos ni llaves)
vault policy write auditoria-denied-policy - <<'HCL'
path "secret/*" {
  capabilities = ["deny"]
}
path "transit/*" {
  capabilities = ["deny"]
}
HCL

# 5) Crear tokens de servicio con politicas separadas (orphan, sin renovar root)
vault token revoke "$TOKEN_SINIESTROS" >/dev/null 2>&1 || true
vault token create -id="$TOKEN_SINIESTROS" -policy=siniestros-policy -no-default-policy -orphan -ttl=72h >/dev/null

vault token revoke "$TOKEN_TERCEROS" >/dev/null 2>&1 || true
vault token create -id="$TOKEN_TERCEROS" -policy=terceros-pci-policy -no-default-policy -orphan -ttl=72h >/dev/null

vault token revoke "$TOKEN_AUDITORIA" >/dev/null 2>&1 || true
vault token create -id="$TOKEN_AUDITORIA" -policy=auditoria-denied-policy -no-default-policy -orphan -ttl=72h >/dev/null

echo "Vault inicializado correctamente con politicas de minimo privilegio."
