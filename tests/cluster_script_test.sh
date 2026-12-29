#!/usr/bin/env bash
# Checks the safety rules of scripts/cluster.sh. Run from the repository root: bash tests/cluster_script_test.sh
source "$(dirname "$0")/lib.sh"
pause_plan=$'  # google_container_node_pool.this["main"] will be updated in-place\nPlan: 0 to add, 2 to change, 0 to destroy.'
down_plan=$'  # google_container_cluster.main will be destroyed\nPlan: 0 to add, 0 to change, 18 to destroy.'
stopped() { ! "$@"; }

sandbox; check "no command: prints help and fails" stopped run </dev/null; check "  help lists the commands" printed pause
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
finish
