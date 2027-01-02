# Helm charts

| Chart | Contents |
|---|---|
| `data` | Postgres, Redis, OpenSearch, Ollama, nightly Postgres backup, default-deny network policy |
| `app` | API, Gradio, Airflow, optional public HTTPS with Google sign-in |

They are separate releases so rolling back the app never touches the databases. Install `data` first.

## Before you start

- All three Terraform roots applied and `scripts/seed-secrets.sh` run. `jina-api-key` must have a value.
  Without Langfuse keys, add `--set langfuse.enabled=false` to the `app` command.
- `kubectl` configured with the command from `terraform output kubectl_login`.

## Build and push the images

CI will do this once the pipelines exist. By hand, with the CI repository cloned next to this one:

```bash
REGISTRY=$(terraform -chdir=terraform/infra output -raw image_registry)
APP=../AgenticRAG-GCP
TAG=$(git -C "$APP" rev-parse --short HEAD)
gcloud auth configure-docker "${REGISTRY%%/*}"
docker build -t "$REGISTRY/api:$TAG" "$APP" && docker push "$REGISTRY/api:$TAG"
docker build -t "$REGISTRY/airflow:$TAG" -f "$APP/airflow/Dockerfile" "$APP" && docker push "$REGISTRY/airflow:$TAG"
```

Commit first: the tag names a commit, but the build uses whatever is in the folder.

## Install

```bash
helm upgrade --install data helm/data -n arxiv --wait --timeout 15m \
  --set backup.bucket=PROJECT_ID-backups

helm upgrade --install app helm/app -n arxiv --wait --timeout 15m --rollback-on-failure \
  --set image.registry="$REGISTRY" --set image.tag="$TAG" --set airflow.pdfBucket=PROJECT_ID-pdfs

helm test app -n arxiv --logs     # passes when Postgres, OpenSearch and Ollama are all healthy
```

On Helm 3, `--rollback-on-failure` is called `--atomic`.

<!-- Story 6.1: added. cluster.sh only turns tracing on for a new install. -->
## Turn on tracing in an existing install

Questions, prompts, answers and retrieved text are sent to Langfuse Cloud. First store both keys with
`scripts/seed-secrets.sh`, using keys from your cloud account (to replace a stored key, see the top of that script). The images must include the tracing fixes (story 6.1).

```bash
# US accounts use https://us.cloud.langfuse.com, EU accounts https://cloud.langfuse.com
helm upgrade app helm/app -n arxiv --reuse-values --wait \
  --set langfuse.enabled=true --set langfuse.host=https://us.cloud.langfuse.com

# Once the secret holds the Langfuse keys, restart the API so that it reads them
kubectl -n arxiv get secret app -o jsonpath='{.data.LANGFUSE__PUBLIC_KEY}' | wc -c   # more than 0
kubectl -n arxiv rollout restart deploy/api
kubectl -n arxiv logs deploy/api | grep -i langfuse   # "tracing initialized"
```

`cluster.sh up` only uses `LANGFUSE=true` for a new install. To turn tracing off again, upgrade with
`--set langfuse.enabled=false`.

## Open it privately

```bash
kubectl -n arxiv port-forward svc/gradio 7861      # http://localhost:7861
kubectl -n arxiv port-forward svc/api 8000         # http://localhost:8000/docs
kubectl -n arxiv port-forward svc/airflow 8080     # user admin
gcloud secrets versions access latest --secret airflow-admin-password
```

To load papers, unpause `arxiv_paper_ingestion` in Airflow and trigger it with a logical date on a weekday.
It fetches the papers from the day before that date.

## Make it public, behind Google sign-in

The API has no login of its own, so traffic stays blocked until sign-in is proven to work.

1. Set `domain` and `allowed_users` in Terraform, apply, and add the `dns_records` at your DNS provider.
2. In the Google Cloud console, set the OAuth consent screen to **External** and add your users as test users.
   Create a **Web application** OAuth client with this redirect URI:
   `https://iap.googleapis.com/v1/oauth/clientIds/CLIENT_ID:handleRedirect`
3. Run `seed-secrets.sh` again to store the client secret.
4. Repeat the `app` command with these added:
   `--set edge.enabled=true --set edge.domain=example.com --set edge.iapClientId=CLIENT_ID`
5. The certificate and load balancer can take a while. Then check that **both** URLs redirect to sign-in:

   ```bash
   for host in app api; do curl -s -o /dev/null -w "$host %{http_code} %{redirect_url}\n" https://$host.example.com/; done
   ```

   Expect `302` and an `accounts.google.com` address for each. Do not continue on anything else; start with
   `kubectl -n arxiv describe gcpbackendpolicy`.
6. Only then add `--set edge.allowTraffic=true`.

## Restore a backup

Copy the dump from the backups bucket, then restore it into a new database and check it before switching over:

```bash
kubectl -n arxiv exec postgres-0 -- createdb -U postgres -O rag_user restored
kubectl -n arxiv exec -i postgres-0 -- pg_restore -U postgres -d restored < STAMP-rag_db.dump
```
