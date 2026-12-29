#!/usr/bin/env bash
# Story 5.1. Destination: tests/cluster_script_harness_test.sh
source "$(git rev-parse --show-toplevel)/tests/lib.sh"
sandbox; CLUSTER=1 YES=1 check "up works when Harness is not set up" run up </dev/null
sandbox; echo 'harness_account_id = "acct"' >>"$box/terraform/infra/terraform.tfvars"
CLUSTER=1 YES=1 check "up works with a Harness account" run up </dev/null
check "  the platform step keeps the delegate" called 'terraform/platform .* plan .*harness_account_id=acct'
finish
