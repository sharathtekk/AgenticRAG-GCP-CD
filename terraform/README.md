# Terraform for the GKE deployment

| Folder | Creates | State |
|---|---|---|
| `bootstrap` | Enabled APIs, state bucket | Local file |
| `infra` | Network, GKE, registry, buckets, IAM, empty secrets, certificate, budget | GCS |
| `platform` | External Secrets Operator, namespaces, storage class, Harness delegate | GCS |

**`infra` starts billing as soon as it is applied.** Read the plan output before you confirm.

## First run

Needs `gcloud`, `gke-gcloud-auth-plugin` and Terraform 1.11 or later. Run from this folder in Git Bash.

```bash
gcloud auth login
gcloud auth application-default login
gcloud config set project PROJECT_ID
gcloud services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com

cd bootstrap
terraform init && terraform apply -var project_id=PROJECT_ID

cd ../infra
cp terraform.tfvars.example terraform.tfvars   # then edit it
terraform init -backend-config="bucket=PROJECT_ID-tfstate"
terraform apply

../../scripts/seed-secrets.sh PROJECT_ID

cd ../platform
terraform init -backend-config="bucket=PROJECT_ID-tfstate"
terraform apply -var project_id=PROJECT_ID      # add -var harness_account_id=... once you have it
```

With a domain set, add the records from `terraform output dns_records` at your DNS provider.

## Stop and start

Run from the repository root in Git Bash, with Docker running:

```bash
scripts/cluster.sh --status   # what exists and what is missing
scripts/cluster.sh --setup    # create what is missing, without starting the VMs
scripts/cluster.sh --up       # set up anything missing, start the VMs, install the app
scripts/cluster.sh pause      # stop the VMs, keep all data
scripts/cluster.sh --down     # delete the cluster, NAT and database disks
```

On a new project, `--setup` and `--up` do the whole "First run" above. They need `terraform.tfvars`, a signed-in account
(`scripts/switch-project.sh`), and the application repository next to this one (or `APP_DIR`).

Both `pause` and `down` stop the main cost. After `pause`, disks and NAT still cost a little. `down` removes those too,
but deletes the papers and search index, and the new cluster gets a new address. Secrets, images, PDFs and backups
survive both. A plain `terraform apply` in `infra` also starts the VMs.

If `kubectl` starts timing out, your public IP has probably changed. Update `admin_cidrs` and apply `infra`.

## Tear down

Uninstall the app and data Helm releases, then `terraform destroy` in `platform`, then in `infra`.
Empty the backups bucket first, since Terraform refuses to delete it with files in it. The database disks
are kept on purpose: list them with `gcloud compute disks list` and delete them, or they keep billing.
