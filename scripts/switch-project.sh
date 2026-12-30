#!/usr/bin/env bash
# Move this repo to another GCP project, Google account and billing account. Run in Git Bash:
#   scripts/switch-project.sh ACCOUNT_EMAIL PROJECT_ID BILLING_ACCOUNT_ID
# It uses one gcloud configuration per project (so the old login stays), signs in, links billing,
# enables two APIs, resets the Terraform credentials and Docker login, and updates terraform.tfvars.
# It does not move data or create or delete resources. Run it again with the old values to go back.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tfvars="$repo/terraform/infra/terraform.tfvars"
state="$repo/terraform/bootstrap/terraform.tfstate"

die() { echo "STOPPED: $*" >&2; exit 1; }
say() { printf '\n== %s\n' "$*"; }
gc() { gcloud "$@" | tr -d '\r'; }
setting() { sed -nE "s/^$1[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\1/p" "$tfvars" | tr -d '\r'; }
put() { # put NAME VALUE : replaces the line in tfvars, or adds it
  if grep -qE "^$1[[:space:]]*=" "$tfvars"; then
    sed -i -E "s/^($1[[:space:]]*=[[:space:]]*)\"[^\"]*\"/\1\"$2\"/" "$tfvars"
  else
    printf '\n%s = "%s"\n' "$1" "$2" >>"$tfvars"
  fi
}

[ $# -eq 3 ] || { sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1; }
account="$1"
project="$2"
billing="$3"
[[ $account == *@*.* ]] || die "'$account' is not an email address"
[[ $project =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || die "'$project' is not a project ID"
[[ $billing =~ ^[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{6}$ ]] || die "'$billing' is not a billing account ID"
[ -f "$tfvars" ] || die "missing $tfvars. See terraform/README.md."

previous="$(gc config configurations list --filter=is_active=true --format='value(name)')"
# Antivirus HTTPS scanning needs this certificate setting, and a new configuration does not inherit it
ca="$(gc config get core/custom_ca_certs_file 2>/dev/null)"

# The bootstrap state says which project was really built; tfvars may be out of date
owner=""
[ ! -f "$state" ] || owner="$(grep -m1 -oE '"project": "[^"]+"' "$state" | cut -d'"' -f4 || true)"
old="${owner:-$(setting project_id)}"

if [ -n "$old" ] && [ "$old" != "$project" ]; then
  say "Checking $old before leaving it"
  if running="$(gc compute instances list --project "$old" --format='value(name)')"; then
    if [ -n "$running" ]; then
      echo "These VMs exist in $old and will keep billing:"
      echo "$running"
      echo "To remove them first, stop here and run: scripts/cluster.sh down"
    else
      echo "No VMs. Stored files, images and secrets there still cost a little."
    fi
  else
    echo "Could not check $old with the current login. Look for running VMs in the console."
  fi
fi

say "Signing in"
switched=""
restore() {
  [ -n "$switched" ] || return 0
  gcloud config configurations activate "$previous" >/dev/null 2>&1 || true
  echo "Went back to the gcloud configuration '$previous'." >&2
}
trap restore EXIT
switched=yes
if [ -n "$(gc config configurations list --filter="name=$project" --format='value(name)')" ]; then
  gcloud config configurations activate "$project"
else
  gcloud config configurations create "$project"
fi
[ -z "$ca" ] || gcloud config set core/custom_ca_certs_file "$ca"
if [ -n "$(gc auth list --filter="account=$account" --format='value(account)')" ]; then
  gcloud config set account "$account"
else
  gcloud auth login "$account"
fi
[ "$(gc config get account)" = "$account" ] || die "signed in as a different account than $account"
gcloud config set project "$project"

# Check access to both before changing anything in the cloud or the repo
gcloud projects describe "$project" >/dev/null || die "$account has no access to project $project"
open="$(gc billing accounts describe "$billing" --format='value(open)')" ||
  die "$account has no access to billing account $billing"
[ "$open" = True ] || die "billing account $billing is closed"

printf '\nAccount:         %s\n' "$account"
printf 'Project:         %s -> %s\n' "${old:-none}" "$project"
printf 'Billing account: %s -> %s\n' "$(setting billing_account)" "$billing"
if [ "${YES:-}" != 1 ]; then
  read -rp "Type 'switch' to continue: " answer
  [ "$answer" = switch ] || die "nothing was changed"
fi

say "Linking billing and enabling APIs"
gcloud billing projects link "$project" --billing-account="$billing" >/dev/null || die "could not link billing"
gcloud services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com --project "$project"

say "Credentials for Terraform. Choose $account in the browser"
gcloud auth application-default login
gcloud auth application-default set-quota-project "$project"
gcloud auth configure-docker "$(setting region | grep . || echo us-central1)-docker.pkg.dev" --quiet

say "Updating the repo"
cp "$tfvars" "$tfvars.bak"
put project_id "$project"
put billing_account "$billing"
# bootstrap keeps its state in a local file. Left in place, the next apply would try to replace
# the old project's state bucket, so keep one file per project.
if [ -n "$owner" ] && [ "$owner" != "$project" ]; then
  [ ! -e "$state.$owner" ] || die "$state.$owner already exists. Move it aside and run this again."
  mv "$state" "$state.$owner"
fi
if [ ! -e "$state" ] && [ -f "$state.$project" ]; then mv "$state.$project" "$state"; fi
switched=""

cat <<EOF

Switched to $project as $account.

To see what this project is missing, then create it and start it:
  scripts/cluster.sh --status
  scripts/cluster.sh --setup
  scripts/cluster.sh --up       # billing for VMs starts here
EOF
