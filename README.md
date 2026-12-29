# AgenticRAG-GCP-CD

Infrastructure and deployment for the arXiv Paper Curator on Google Kubernetes Engine.

| Repository | Holds |
|---|---|
| [AgenticRAG-GCP](https://github.com/sharathtekk/AgenticRAG-GCP) (CI) | Application code, tests, Dockerfiles |
| AgenticRAG-GCP-CD (this one) | Terraform, Helm charts, secret setup |

## How the two connect

CI builds two images, `api` (also runs the Gradio UI) and `airflow`, and pushes them to Artifact Registry
tagged with the CI repository's commit SHA. A deployment installs the charts here with that SHA as `image.tag`.
That registry and tag are the only link between the repositories.

Some changes need both. A new application setting is read in `src/config.py` in the CI repository and given its
value in `helm/app/templates/config.yaml` here. Release the chart first when the new image needs the setting.

## Contents

| Path | Purpose |
|---|---|
| [terraform/](terraform/README.md) | Network, GKE, registry, buckets, IAM, certificate, budget, cluster add-ons |
| [scripts/cluster.sh](scripts/cluster.sh) | Pause, delete or restart the cluster to control cost |
| [scripts/seed-secrets.sh](scripts/seed-secrets.sh) | Fills Secret Manager without values reaching Git or Terraform state |
| [tests/](tests/cluster_script_test.sh) | Safety checks for `cluster.sh`, using fake cloud commands: `bash tests/cluster_script_test.sh` |
| [docs/](docs/implementation-plan.md) | Implementation plan, [stories](docs/stories.md) and tests for stories not built yet |
| [helm/](helm/README.md) | `data` chart (databases, Ollama, backups) and `app` chart (API, UI, Airflow, public access) |

Start with the Terraform guide, then the Helm guide. **Applying Terraform starts billing.**
