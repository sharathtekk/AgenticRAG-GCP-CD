#!/usr/bin/env bash
# Checks the safety rules of scripts/cluster.sh. Run from the repository root: bash tests/cluster_script_test.sh
source "$(dirname "$0")/lib.sh"
pause_plan=$'  # google_container_node_pool.this["main"] will be updated in-place\nPlan: 0 to add, 2 to change, 0 to destroy.'
down_plan=$'  # google_container_cluster.main will be destroyed\nPlan: 0 to add, 0 to change, 18 to destroy.'
stopped() { ! "$@"; }

sandbox; check "no command: prints help and fails" stopped run </dev/null; check "  help lists the commands" printed -e --setup
sandbox; check "pause without a cluster stops" stopped run pause </dev/null; check "  Terraform is not started" not_called '^docker'

export CLUSTER=1 PLAN_CODE=2
sandbox; PLAN="$pause_plan" check "pause, not confirmed: stops" stopped run pause <<<no; check "  nothing applied" not_called ' apply '
sandbox; PLAN="$pause_plan" check "pause, confirmed: succeeds" run pause <<<pause; check "  plan applied" called ' apply '
sandbox; PLAN="$down_plan" YES=1 check "pause refuses a plan that deletes" stopped run pause; check "  nothing applied" not_called ' apply '

sandbox; RULES=gkegw1-public PLAN="$down_plan" YES=1 check "down stops while a public load balancer exists" stopped run down; check "  nothing applied" not_called ' apply '
sandbox; RULES_ERROR=1 PLAN="$down_plan" YES=1 check "down stops if load balancers cannot be checked" stopped run down; check "  nothing applied" not_called ' apply '
sandbox; CLUSTER_ERROR=1 PLAN="$down_plan" YES=1 check "down stops if the cluster cannot be checked" stopped run down; check "  add-on state kept" not_called ' state rm '
for kept in google_secret_manager_secret.this google_storage_bucket.this google_artifact_registry_repository.images; do
  sandbox; PLAN="  # $kept will be destroyed" YES=1 check "down refuses to delete $kept" stopped run down; check "  nothing applied" not_called ' apply '
done
export DISKS="pvc-a pvc-b"
sandbox; PLAN="$down_plan" check "down, not confirmed: stops" stopped run down <<<no
check "  nothing applied" not_called ' apply '; check "  no disk deleted" not_called 'disks delete'
sandbox; PLAN="$down_plan" check "down, confirmed: succeeds" run down <<<delete
check "  disk a deleted" called 'disks delete pvc-a'; check "  disk b deleted" called 'disks delete pvc-b'

sandbox; PLAN="$down_plan" YES=1 check "up refuses a plan that deletes" stopped run up; check "  nothing applied" not_called ' apply '
sandbox; PLAN="$pause_plan" check "up, not confirmed: stops" stopped run up <<<no; check "  nothing applied" not_called ' apply '
sandbox; PLAN_CODE=0 check "up with the VMs already on, not confirmed: stops" stopped run up <<<no
check "  add-ons and app untouched" not_called '^(kubectl|helm) '

# Setting up. EMPTY=1 is a new project with nothing in it
unset CLUSTER DISKS; export PLAN_CODE=2
create_plan=$'  # google_container_cluster.main will be created\nPlan: 20 to add, 0 to change, 0 to destroy.'
sandbox; EMPTY=1 check "--status on an empty project succeeds" run --status </dev/null
check "  reports the state bucket missing" printed 'MISSING  Terraform state bucket'
check "  changes nothing" not_called '^docker|services enable|versions add'
sandbox; EMPTY=1 check "--setup, not confirmed: stops" stopped run --setup <<<no
check "  nothing created" not_called ' apply |services enable|docker (build|push)'
keys=$'setup\ncreate\njina-key\n\n\n\n\n'
sandbox; EMPTY=1 PLAN="$create_plan" check "--setup, confirmed: succeeds" run --setup <<<"$keys"
check "  state bucket created first" called 'terraform/bootstrap .* apply '
check "  infrastructure created with the VMs off" called 'terraform/infra .* plan .*running=false'
check "  Jina key saved" called 'versions add jina-api-key'
check "  images pushed" called 'docker push .*/airflow:'
check "  no add-ons or app installed" not_called 'terraform/platform|helm .*upgrade'
sandbox; EMPTY=1 PLAN="$create_plan" check "--setup, infrastructure not confirmed: stops" stopped run --setup <<<$'setup\nno'
check "  infrastructure not applied" not_called 'terraform/infra .* apply '
sandbox; CLUSTER=1 PLAN_CODE=0 check "--setup with nothing missing asks nothing" run --setup </dev/null
check "  nothing created" not_called ' apply |docker (build|push)|versions add'
sandbox; echo '{"project": "other-project"}' >"$box/terraform/bootstrap/terraform.tfstate"
EMPTY=1 YES=1 check "--setup refuses another project's bootstrap state" stopped run --setup </dev/null
check "  nothing applied" not_called ' apply '
sandbox; EMPTY=1 check "down on a project that was never set up stops" stopped run --down </dev/null
check "  Terraform is not started" not_called '^docker'
sandbox; CLUSTER=1 PLAN_CODE=0 check "--up with everything present succeeds" run --up <<<up
check "  nothing rebuilt" not_called 'docker (build|push)|versions add|services enable'
finish
