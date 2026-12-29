#!/usr/bin/env bash
# Stop and start the GKE deployment to control cost. Run in Git Bash:
#   scripts/cluster.sh status   show what exists and is costing money (changes nothing)
#   scripts/cluster.sh pause    stop the VMs, keep all data
#   scripts/cluster.sh down     delete the cluster, NAT and all database data
#   scripts/cluster.sh up       start again after either one
# Secrets, images, PDFs and backups survive "down", so "up" does not ask for keys again.
# Options (environment): YES=1 skips confirmations, IMAGE_TAG=abc1234 picks the images for a new install,
# LANGFUSE=true turns tracing on for a new install.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tfvars="$repo/terraform/infra/terraform.tfvars"
[ -f "$tfvars" ] || { echo "Missing $tfvars. See terraform/README.md." >&2; exit 1; }
setting() { local v; v="$(sed -nE "s/^$1[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\1/p" "$tfvars")"; echo "${v:-$2}"; }
project="$(setting project_id "")"
region="$(setting region us-central1)"
zone="$(setting zone us-central1-a)"
registry="$region-docker.pkg.dev/$project/arxiv"
context="gke_${project}_${zone}_arxiv"
disk_filter='labels.goog-k8s-cluster-name=arxiv AND name~^pvc-'
[ -n "$project" ] || { echo "project_id is not set in $tfvars" >&2; exit 1; }

say() { printf '\n== %s\n' "$*"; }
die() { echo "STOPPED: $*" >&2; exit 1; }
confirm() { # confirm WORD
  [ "${YES:-}" = 1 ] && return
  local answer; read -rp "Type '$1' to continue: " answer
  [ "$answer" = "$1" ] || die "nothing was changed"
}
gc() { gcloud "$@" --project "$project" | tr -d '\r'; }
k() { kubectl --context "$context" "$@"; }
cluster_exists() { # stops on an error, so a failed check is never taken for "no cluster"
  local name
  name="$(gc container clusters list --filter='name=arxiv' --format='value(name)')" || die "could not check whether the cluster exists"
  [ -n "$name" ]
}

# Terraform runs in Docker because antivirus HTTPS scanning can break its provider connections on Windows
native() { if command -v cygpath >/dev/null; then cygpath -m "$1"; else echo "$1"; fi; }
tf() { # tf ROOT ARGS...
  local root="$1" dir ca; shift
  dir="$(native "$(gcloud info --format='value(config.paths.global_config_dir)' | tr -d '\r')")"
  [ -f "$dir/application_default_credentials.json" ] || die "run: gcloud auth application-default login"
  local opts=(-v "$(native "$repo"):/repo" -v "tfdata-$root:/tfdata" -v "$dir/application_default_credentials.json:/adc.json:ro"
    -e GOOGLE_APPLICATION_CREDENTIALS=/adc.json -e TF_DATA_DIR=/tfdata -e TF_IN_AUTOMATION=1 -w "/repo/terraform/$root")
  ca="$(gcloud config get core/custom_ca_certs_file 2>/dev/null | tr -d '\r')"
  [ -z "$ca" ] || opts+=(-v "$(native "$ca"):/ca.pem:ro" -e SSL_CERT_FILE=/ca.pem)
  MSYS_NO_PATHCONV=1 docker run --rm "${opts[@]}" hashicorp/terraform:1.17.3 "$@"
}
tf_init() { tf "$1" init -reconfigure -input=false -no-color -lockfile=readonly -backend-config="bucket=$project-tfstate" >/dev/null || die "terraform init failed in $1"; }

# plan ROOT ARGS... : saves a plan, prints a summary. Sets $plan_text and $has_changes
plan() {
  local root="$1" rc=0; shift
  plan_text="$(tf "$root" plan -input=false -no-color -detailed-exitcode -out=/tfdata/cluster-sh.tfplan "$@" 2>&1)" || rc=$?
  case $rc in
    0) has_changes=no; echo "Nothing to change in $root." ;;
    2) has_changes=yes; grep -E '^  # .* (will|must) be|^Plan:' <<<"$plan_text" || true ;;
    *) echo "$plan_text" >&2; die "terraform plan failed in $root" ;;
  esac
}
apply() { tf "$1" apply -input=false -no-color /tfdata/cluster-sh.tfplan; }

connect() {
  gc container clusters get-credentials arxiv --zone "$zone"
  local error ip
  until error="$(k get --raw /version --request-timeout=15s 2>&1)"; do
    ip="$(gc container clusters describe arxiv --zone "$zone" --format='value(endpoint)')"
    echo "$error" | tail -1
    if [[ $error == *x509* ]]; then
      echo "Antivirus is replacing the cluster's certificate. In Norton, exclude https://$ip/* from HTTPS scanning."
      echo "The address is new each time the cluster is recreated."
    else
      echo "If this is a timeout, your public IP may have changed. It is now $(curl -s4 https://checkip.amazonaws.com)."
      echo "Set admin_cidrs in terraform/infra/terraform.tfvars, then run this script again."
    fi
    [ -t 0 ] || die "cannot reach the cluster at $ip"
    read -rp "Press Enter to retry, or Ctrl+C to stop (VMs keep billing): " _
  done
}

status() {
  local name
  say "$project"
  if cluster_exists; then
    gc container clusters list --format='table(name,status)'
  else echo "Cluster: none"; fi
  say "VMs (the main cost)"; gc compute instances list --format='table(name,status,machineType.basename())'
  say "Disks";              gc compute disks list --format='table(name,sizeGb)'
  say "NAT gateways";       name="$(gc compute routers list --format='value(name)')"
  [ -z "$name" ] || gc compute routers nats list --router arxiv --region "$region" --format='table(name)'
  say "Kept after 'down' (small storage cost)"
  gc storage buckets list --format='value(name)'; echo "$registry"
}

pause() {
  cluster_exists || die "there is no cluster to pause"
  tf_init infra; plan infra -var running=false
  [ $has_changes = yes ] || return 0
  grep -q '^Plan: 0 to add, .* 0 to destroy' <<<"$plan_text" || die "pausing should only change the node pools"
  confirm pause; apply infra
  say "Paused. Data is kept. Start again with: scripts/cluster.sh up"
}

down() {
  local rules disk disks addresses
  # Asks Google Cloud, not the cluster, so this also works when the cluster cannot be reached
  rules="$(gc compute forwarding-rules list --filter='loadBalancingScheme~^EXTERNAL' --format='value(name)')" ||
    die "could not check for public load balancers"
  [ -z "$rules" ] || die "a public load balancer exists and would be left billing ($rules).
First run: helm --kube-context $context uninstall app -n arxiv. Then wait a few minutes and try again."
  tf_init infra
  plan infra -destroy -target=google_container_cluster.main -target=google_compute_router_nat.main
  if grep -qE '^  # google_(secret_manager_secret|storage_bucket|artifact_registry_repository)\..* will be destroyed' <<<"$plan_text"; then
    die "the plan would delete secrets, buckets or images"
  fi
  disks="$(gc compute disks list --filter="$disk_filter" --format='value(name)')"
  say "Database disks that will also be deleted"; echo "${disks:-none}"
  if [ $has_changes = no ] && [ -z "$disks" ]; then echo "Already down."; else
    echo; echo "This permanently deletes the papers, search index and Airflow history. Secrets, images, PDFs and backups stay."
    confirm delete
    [ $has_changes = no ] || apply infra
    for disk in $disks; do gc compute disks delete "$disk" --zone "$zone" --quiet; done
  fi
  # The add-ons were deleted with the cluster, so forget them. "up" installs them again.
  if ! cluster_exists; then
    tf_init platform
    addresses="$(tf platform state list | tr -d '\r')"
    # shellcheck disable=SC2086
    [ -z "$addresses" ] || tf platform state rm $addresses
  fi
  say "Down. Create it again with: scripts/cluster.sh up"
}

up() {
  local tag releases resource
  tf_init infra; plan infra -var running=true
  grep -qE '[1-9][0-9]* to destroy' <<<"$plan_text" && die "starting should not delete anything"
  echo; echo "This starts the VMs if they are off (billing starts), then installs whatever is missing."
  confirm up
  [ $has_changes = no ] || apply infra
  say "Connecting to the cluster"; connect
  k wait --for=condition=Ready nodes --all --timeout=300s

  say "Cluster add-ons"
  tf_init platform; plan platform -var "project_id=$project" -var "zone=$zone"
  grep -qE '[1-9][0-9]* to destroy' <<<"$plan_text" && die "starting should not delete anything"
  [ $has_changes = no ] || apply platform
  k -n external-secrets wait --for=condition=Available deploy --all --timeout=300s
  k wait clustersecretstore/gcp --for=condition=Ready --timeout=180s

  # Existing releases are left as they are, so settings added by hand are not lost
  releases=" $(helm --kube-context "$context" list -n arxiv --deployed -q | tr '\r\n' '  ') "
  if [[ $releases != *" data "* ]]; then
    say "Installing the databases"
    helm --kube-context "$context" upgrade --install data "$repo/helm/data" -n arxiv --wait --timeout 15m \
      --set "backup.bucket=$project-backups"
  fi
  if [[ $releases != *" app "* ]]; then
    tag="${IMAGE_TAG:-$(gc artifacts docker images list "$registry/airflow" --include-tags --filter='tags:*' \
      --sort-by=~CREATE_TIME --limit=1 --format='value(tags)' 2>/dev/null | cut -d, -f1)}"
    [ -n "$tag" ] || die "no images in $registry. Build and push them first (helm/README.md)"
    say "Installing the app, images $tag"
    helm --kube-context "$context" upgrade --install app "$repo/helm/app" -n arxiv --wait --timeout 15m \
      --set "image.registry=$registry" --set "image.tag=$tag" --set "airflow.pdfBucket=$project-pdfs" \
      --set "langfuse.enabled=${LANGFUSE:-false}"
  fi
  say "Waiting for everything to be ready"
  for resource in statefulset/{postgres,redis,opensearch,ollama} deploy/{api,gradio,airflow}; do
    k -n arxiv rollout status "$resource" --timeout=600s
  done
  helm --kube-context "$context" test app -n arxiv --logs --timeout 6m
  say "Up. After 'down', Airflow is empty and its daily run is off: load papers as described in helm/README.md"
}

case "${1:-}" in
  status | pause | down | up) "$1" ;;
  *) sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
