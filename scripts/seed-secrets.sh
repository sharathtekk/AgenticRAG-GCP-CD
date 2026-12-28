#!/usr/bin/env bash
# Fill the empty Secret Manager secrets created by terraform/infra.
# Safe to re-run: a secret that already has a value is skipped.
# To change one: printf '%s' NEW_VALUE | gcloud secrets versions add NAME --data-file=- --project PROJECT_ID
set -euo pipefail

project="${1:?Usage: seed-secrets.sh PROJECT_ID}"

has_value() {
  local versions
  # A failed lookup must stop the script. Treating it as "empty" could replace a live password.
  versions="$(gcloud secrets versions list "$1" --project "$project" --filter="state=ENABLED" --limit=1 --format="value(name)")" ||
    { echo "Could not read secret $1. Has infra been applied?" >&2; exit 1; }
  [ -n "$versions" ]
}

add() { printf '%s' "$2" | gcloud secrets versions add "$1" --project "$project" --data-file=- >/dev/null; }

generate() {
  if has_value "$1"; then echo "skip      $1 (already set)"; return; fi
  local value
  value="$("$2")"
  add "$1" "$value"
  echo "generated $1"
}

ask() {
  if has_value "$1"; then echo "skip      $1 (already set)"; return; fi
  local value
  read -rsp "$2 (Enter to skip): " value
  echo
  value="${value%$'\r'}"
  if [ -z "$value" ]; then echo "EMPTY     $1 (re-run this script to set it)"; return; fi
  add "$1" "$value"
  echo "saved     $1"
}

password() { openssl rand -hex 24; } # hex is safe inside database URLs
fernet_key() { openssl rand -base64 32 | tr '+/' '-_' | tr -d '\r\n'; }

for name in postgres-admin-password postgres-rag-password postgres-airflow-password redis-password \
  airflow-admin-password airflow-webserver-secret-key; do
  generate "$name" password
done
generate airflow-fernet-key fernet_key

ask jina-api-key "Jina API key"
ask langfuse-public-key "Langfuse public key (pk-lf-...)"
ask langfuse-secret-key "Langfuse secret key (sk-lf-...)"
ask iap-client-secret "IAP OAuth client secret"
ask harness-delegate-token "Harness delegate token"
