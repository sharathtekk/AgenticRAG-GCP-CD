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
  cp "$REPO/scripts/cluster.sh" "$box/scripts/"
  echo 'project_id = "demo"' >"$box/terraform/infra/terraform.tfvars"
  cat >"$box/bin/gcloud" <<'STUB'
#!/usr/bin/env bash
echo "gcloud $*" >>"$LOG"
case "$*" in
  info*) echo "$CONF" ;;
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
