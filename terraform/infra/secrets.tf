# Containers only. scripts/seed-secrets.sh adds the values, so none reach Terraform state.
locals {
  secrets = toset([
    "postgres-admin-password",
    "postgres-rag-password",
    "postgres-airflow-password",
    "redis-password",
    "airflow-admin-password",
    "airflow-fernet-key",
    "airflow-webserver-secret-key",
    "jina-api-key",
    "langfuse-public-key",
    "langfuse-secret-key",
    "iap-client-secret",
    "harness-delegate-token",
  ])
}

resource "google_secret_manager_secret" "this" {
  for_each  = local.secrets
  secret_id = each.value

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_iam_member" "external_secrets" {
  for_each  = google_secret_manager_secret.this
  secret_id = each.value.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "${local.workload_principal}/ns/external-secrets/sa/external-secrets"

  depends_on = [google_container_cluster.main]
}
