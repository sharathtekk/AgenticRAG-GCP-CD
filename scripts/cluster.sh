#!/usr/bin/env bash
# Set up, start and stop the GKE deployment. Run in Git Bash, with Docker running:
#   scripts/cluster.sh --status   list what exists, what is missing and what is costing money (changes nothing)
#   scripts/cluster.sh --setup    create what is missing (project resources, secrets, images) without starting the VMs
#   scripts/cluster.sh --up       set up anything missing, start the VMs and install the app
#   scripts/cluster.sh --down     delete the cluster, NAT and all database data
#   scripts/cluster.sh pause      stop the VMs, keep all data
# Secrets, images, PDFs and backups survive "down", so "up" does not ask for keys again.
# Options (environment): YES=1 skips confirmations, APP_DIR=path to the application repository,
# IMAGE_TAG=abc1234 picks the images for a new install, LANGFUSE=true turns tracing on for a new install.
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
  [ "${answer%$'\r'}" = "$1" ] || die "nothing more was changed"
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
no_deletes() { if grep -qE '[1-9][0-9]* to destroy' <<<"$plan_text"; then die "$1 should not delete anything"; fi; }

# ---- What exists ----

item() { # item FOUND LABEL KIND : prints one line, and records KIND if FOUND is empty
  if [ -n "$1" ]; then echo "  present  $2"; else echo "  MISSING  $2"; missing="$missing $3"; fi
}
is_missing() { [[ " $missing " == *" $1 "* ]]; }
has_api() { grep -qx "$1.googleapis.com" <<<"$enabled"; }
query() { gc "$@" || die "could not check: gcloud $*"; } # an error is never taken for "missing"
state_bucket() {
  local names; names="$(query storage buckets list --format='value(name)')" || exit 1
  grep -x "$project-tfstate" <<<"$names" || true
}
need_state() {
  local found; found="$(state_bucket)" || exit 1
  [ -n "$found" ] || die "$project has not been set up. Run: scripts/cluster.sh --setup"
}

# check : lists every component. Sets $missing to the kinds that need creating
check() {
  local api apis off="" buckets="" found="" router="" names="" secrets="" name suffix
  missing=""
  enabled="$(query services list --enabled --format='value(config.name)')" || exit 1

  say "$project: what exists"
  apis="$(grep -oE '"[a-z]+\.googleapis\.com"' "$repo/terraform/bootstrap/main.tf" | tr -d '"\r')"
  for api in $apis; do grep -qx "$api" <<<"$enabled" || off="$off ${api%.googleapis.com}"; done
  if [ -z "$off" ]; then item yes "APIs" apis; else item "" "APIs, not enabled:$off" apis; fi

  buckets="$(query storage buckets list --format='value(name)')" || exit 1
  item "$(grep -x "$project-tfstate" <<<"$buckets" || true)" "Terraform state bucket" state

  ! has_api compute || found="$(query compute networks list --filter='name=arxiv' --format='value(name)')" || exit 1
  item "$found" "Network" infra
  found=""
  ! has_api compute || router="$(query compute routers list --filter='name=arxiv' --format='value(name)')" || exit 1
  [ -z "$router" ] || found="$(query compute routers nats list --router arxiv --region "$region" --format='value(name)')" || exit 1
  item "$found" "NAT gateway" infra
  found=""
  ! has_api container || found="$(query container clusters list --filter='name=arxiv' --format='value(name)')" || exit 1
  local cluster="$found"
  item "$cluster" "GKE cluster" infra
  found=""
  ! has_api artifactregistry || names="$(query artifacts repositories list --location "$region" --format='value(name.basename())')" || exit 1
  item "$(grep -x arxiv <<<"$names" || true)" "Image registry" infra
  for suffix in pdfs backups; do item "$(grep -x "$project-$suffix" <<<"$buckets" || true)" "Bucket $project-$suffix" infra; done

  ! has_api secretmanager || secrets="$(query secrets list --format='value(name.basename())')" || exit 1
  for name in $(sed -n '/secrets = toset(\[/,/\])/p' "$repo/terraform/infra/secrets.tf" | grep -oE '"[a-z-]+"' | tr -d '"'); do
    found=""
    ! grep -qx "$name" <<<"$secrets" ||
      found="$(query secrets versions list "$name" --filter='state=ENABLED' --limit=1 --format='value(name)')" || exit 1
    case $name in
      langfuse-* | iap-client-secret | harness-*) # optional features
        if [ -n "$found" ]; then echo "  present  Secret $name"; else echo "  unset    Secret $name (optional)"; fi ;;
      *) item "$found" "Secret $name" secrets ;;
    esac
  done

  for name in api airflow; do
    found=""
    [ -z "$(grep -x arxiv <<<"$names" || true)" ] ||
      found="$(query artifacts docker images list "$registry/$name" --include-tags --filter='tags:*' --limit=1 --format='value(tags)')" || exit 1
    item "$found" "Image $name" images
  done

  cluster_found="$cluster"
}

preflight() {
  local tool billed
  for tool in gcloud docker kubectl helm openssl git; do command -v "$tool" >/dev/null || die "$tool is not installed"; done
  docker info >/dev/null 2>&1 || die "Docker is not running"
  gcloud projects describe "$project" >/dev/null || die "the signed-in account cannot open $project (scripts/switch-project.sh)"
  billed="$(gc billing projects describe "$project" --format='value(billingEnabled)' 2>/dev/null || true)"
  [ "$billed" != False ] || die "billing is not enabled on $project (scripts/switch-project.sh)"
}

# ---- Creating what is missing ----

bootstrap() { # APIs and the state bucket. Its own state is a local file
  local state="$repo/terraform/bootstrap/terraform.tfstate" owner=""
  [ ! -f "$state" ] || owner="$(grep -m1 -oE '"project": "[^"]+"' "$state" | cut -d'"' -f4 || true)"
  [ -z "$owner" ] || [ "$owner" = "$project" ] ||
    die "terraform/bootstrap/terraform.tfstate belongs to $owner. Rename it to terraform.tfstate.$owner and run again."
  say "APIs and state bucket"
  gc services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com
  tf bootstrap init -input=false -no-color -lockfile=readonly >/dev/null || die "terraform init failed in bootstrap"
  # A bucket that exists without local state (another computer made it) is adopted, not recreated
  local found; found="$(state_bucket)" || exit 1
  if [ -n "$found" ] && ! tf bootstrap state list 2>/dev/null | tr -d '\r' | grep -qx google_storage_bucket.state; then
    tf bootstrap import -input=false -no-color -var "project_id=$project" -var "region=$region" \
      google_storage_bucket.state "$project-tfstate"
  fi
  plan bootstrap -var "project_id=$project" -var "region=$region"
  no_deletes setup
  [ $has_changes = no ] || apply bootstrap ||
    die "bootstrap failed. Newly enabled APIs can take a few minutes; run the same command again."
}

infra() { # infra RUNNING WORD : WORD "up" is always confirmed, "create" only when something changes
  say "Infrastructure"
  tf_init infra; plan infra -var "running=$1"
  no_deletes "$2"
  if [ "$2" = up ]; then
    echo; echo "This starts the VMs if they are off (billing starts), then installs whatever is missing."
    confirm up
  elif [ $has_changes = yes ]; then
    echo; echo "This creates the resources above. NAT and storage have a small cost. A new cluster starts one VM briefly."
    confirm create
  fi
  [ $has_changes = no ] || apply infra || die "terraform apply failed in infra. Fix the error above and run again."
}

secrets() {
  is_missing secrets || is_missing infra || return 0
  say "Secrets (generated passwords, then your API keys)"
  bash "$repo/scripts/seed-secrets.sh" "$project"
  local found
  found="$(query secrets versions list jina-api-key --filter='state=ENABLED' --limit=1 --format='value(name)')" || exit 1
  [ -n "$found" ] || die "jina-api-key has no value and the app needs it. Run the same command again."
}

images() {
  is_missing images || return 0
  local app="${APP_DIR:-}" dir tag name file
  if [ -z "$app" ]; then
    for dir in "$repo/../arxiv-paper-curator" "$repo/../AgenticRAG-GCP"; do [ ! -f "$dir/airflow/Dockerfile" ] || { app="$dir"; break; }; done
  fi
  [ -f "$app/airflow/Dockerfile" ] || die "application repository not found. Set APP_DIR to its folder."
  tag="${IMAGE_TAG:-$(git -C "$app" rev-parse --short HEAD 2>/dev/null || date +%Y%m%d%H%M%S)}"
  say "Building images $tag from $app"
  [ -z "$(git -C "$app" status --porcelain 2>/dev/null)" ] || echo "WARNING: $app has uncommitted changes. They go into the images."
  gcloud auth configure-docker "$region-docker.pkg.dev" --quiet
  for name in api airflow; do
    file="$app/Dockerfile"; [ $name = api ] || file="$app/airflow/Dockerfile"
    docker build -t "$registry/$name:$tag" -f "$(native "$file")" "$(native "$app")" || die "could not build the $name image"
    docker push "$registry/$name:$tag" || die "could not push the $name image"
  done
}

connect() {
  gc container clusters get-credentials arxiv --zone "$zone"
  local error ip
  until error="$(MSYS_NO_PATHCONV=1 k get --raw /version --request-timeout=15s 2>&1)"; do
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

# ---- Commands ----

status() {
  check
  local found name
  if [ -n "$cluster_found" ]; then
    if found="$(helm --kube-context "$context" list -n arxiv --deployed -q 2>/dev/null | tr '\r\n' '  ')"; then
      for name in data app; do
        if [[ " $found " == *" $name "* ]]; then echo "  present  Helm release $name"; else echo "  MISSING  Helm release $name (installed by --up)"; fi
      done
    else echo "  unknown  Helm releases (kubectl cannot reach the cluster)"; fi
  fi
  if has_api compute; then
    say "VMs (the main cost)"; gc compute instances list --format='table(name,status,machineType.basename())'
    say "Disks";              gc compute disks list --format='table(name,sizeGb)'
  else say "VMs and disks"; echo "none (Compute Engine is not enabled)"; fi
}

setup() {
  preflight; check
  local running=false vms=""
  if [ -n "$missing" ]; then
    echo; echo "The MISSING items will be created (Helm releases are left to --up). The VMs are not started."
    confirm setup
  fi
  if is_missing apis || is_missing state; then bootstrap; fi
  # Setup must never stop VMs that are already running
  vms="$(query compute instances list --filter='name~^gke-arxiv' --format='value(name)')" || exit 1
  [ -z "$vms" ] || running=true
  infra "$running" create
  secrets; images
  say "Set up. Start it with: scripts/cluster.sh --up"
}

pause() {
  need_state
  cluster_exists || die "there is no cluster to pause"
  tf_init infra; plan infra -var running=false
  [ $has_changes = yes ] || return 0
  grep -q '^Plan: 0 to add, .* 0 to destroy' <<<"$plan_text" || die "pausing should only change the node pools"
  confirm pause; apply infra
  say "Paused. Data is kept. Start again with: scripts/cluster.sh --up"
}

down() {
  local rules disk disks addresses
  need_state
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
  say "Down. Create it again with: scripts/cluster.sh --up"
}

up() {
  local tag releases resource
  preflight; check
  if is_missing apis || is_missing state; then
    echo; echo "This project is not set up yet. The MISSING items will be created."
    confirm setup
    bootstrap
  fi
  infra true up
  secrets; images
  say "Connecting to the cluster"; connect
  k wait --for=condition=Ready nodes --all --timeout=300s

  say "Cluster add-ons"
  tf_init platform; plan platform -var "project_id=$project" -var "zone=$zone"
  no_deletes up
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
    [ -n "$tag" ] || die "no images in $registry. Run: scripts/cluster.sh --setup"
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
  say "Up. A new or recreated Airflow is empty and its daily run is off: load papers as described in helm/README.md"
}

command="${1:-}"
case "${command#--}" in
  status | setup | up | down | pause) "${command#--}" ;;
  *) sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
