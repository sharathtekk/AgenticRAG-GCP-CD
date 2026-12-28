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

```bash
cd infra
terraform apply -var running=false   # VMs stop; disks, load balancer and NAT still cost a little
terraform apply                      # back up
```

If `kubectl` starts timing out, your public IP has probably changed. Update `admin_cidrs` and apply `infra`.

## Tear down

Uninstall the app and data Helm releases, then `terraform destroy` in `platform`, then in `infra`.
Empty the backups bucket first, since Terraform refuses to delete it with files in it. The database disks
are kept on purpose: list them with `gcloud compute disks list` and delete them, or they keep billing.
