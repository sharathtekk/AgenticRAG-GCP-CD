# Shared by the tests here. Runs scripts/cluster.sh against fake gcloud, docker, kubectl and helm commands,
# so nothing reaches Google Cloud. Set REPO to the repository root.
REPO="${REPO:-$(git rev-parse --show-toplevel)}"
failures=0
check() { # check DESCRIPTION COMMAND...
  local name="$1"; shift
  if "$@"; then echo "ok    $name"; else echo "FAIL  $name"; failures=$((failures + 1)); fi
}
finish() { echo "failures: $failures"; [ "$failures" = 0 ]; }
sandbox() {
  box="$(mktemp -d)"; export LOG="$box/calls" CONF="$box/conf"
  mkdir -p "$box/scripts" "$box/bin" "$box/terraform/infra" "$CONF"; : >"$LOG"; echo '{}' >"$CONF/application_default_credentials.json"
  cp "$REPO/scripts/cluster.sh" "$REPO/scripts/seed-secrets.sh" "$box/scripts/"
  mkdir -p "$box/terraform/bootstrap" "$box/app/airflow"; export BOX="$box" APP_DIR="$box/app"
  cp "$REPO/terraform/bootstrap/main.tf" "$box/terraform/bootstrap/"
  cp "$REPO/terraform/infra/secrets.tf" "$box/terraform/infra/"
  : >"$box/app/Dockerfile"; : >"$box/app/airflow/Dockerfile"
  echo 'project_id = "demo"' >"$box/terraform/infra/terraform.tfvars"
  cat >"$box/bin/gcloud" <<'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >>"$LOG"
case "$*" in
  info*) echo "$CONF" ;;
  *"billing projects describe"*) echo True ;;
  *"services list"*) [ -n "${EMPTY:-}" ] || grep -oE '[a-z]+\.googleapis\.com' "$BOX/terraform/bootstrap/main.tf" ;;
  *"buckets list"*) [ -n "${EMPTY:-}" ] || printf 'demo-%s\n' tfstate pdfs backups ;;
  *"networks list"*|*"routers list"*|*"nats list"*|*"repositories list"*) [ -n "${EMPTY:-}" ] || echo arxiv ;;
  *"secrets list"*) [ -n "${EMPTY:-}" ] || sed -n '/toset(\[/,/\])/p' "$BOX/terraform/infra/secrets.tf" | grep -oE '"[a-z-]+"' | tr -d '"' ;;
  *"versions list"*) [ -n "${EMPTY:-}" ] && ! grep -q "versions add $4 " "$LOG" || echo 1 ;;
  *"versions add"*) cat >/dev/null ;;
  *"images list"*) [ -n "${EMPTY:-}" ] || echo abc1234 ;;
  *"clusters list"*) [ -z "${CLUSTER_ERROR:-}" ] || exit 1; [ -z "${CLUSTER:-}" ] || echo arxiv ;;
  *"forwarding-rules list"*) [ -z "${RULES_ERROR:-}" ] || exit 1; [ -z "${RULES:-}" ] || echo "$RULES" ;;
  *"disks list"*) [ -z "${DISKS:-}" ] || printf '%s\n' $DISKS ;;
esac
STUB
  cat >"$box/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >>"$LOG"
case " $* " in
  *" plan "*) printf '%s\n' "${PLAN:-No changes.}"; exit "${PLAN_CODE:-0}" ;;
  *" state list "*) echo helm_release.external_secrets ;;
esac
STUB
  cat >"$box/bin/kubectl" <<'STUB'
#!/usr/bin/env bash
echo "kubectl $*" >>"$LOG"
STUB
  cat >"$box/bin/helm" <<'STUB'
#!/usr/bin/env bash
echo "helm $*" >>"$LOG"
case "$*" in *" list "*) printf 'app\ndata\n' ;; esac
STUB
  chmod +x "$box"/bin/*
}
run() { PATH="$box/bin:$PATH" bash "$box/scripts/cluster.sh" "$@" >"$box/out" 2>&1; } # answers come from stdin
called() { grep -qE -- "$1" "$LOG"; }
not_called() { ! called "$1"; }
printed() { grep -q -- "$1" "$box/out"; }
