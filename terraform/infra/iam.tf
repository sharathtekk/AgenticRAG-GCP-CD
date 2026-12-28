# Pods get access through their Kubernetes service account (Workload Identity). No keys exist.
# The namespace and service account names here must match the Helm charts.
locals {
  workload_principal = "principal://iam.googleapis.com/projects/${data.google_project.this.number}/locations/global/workloadIdentityPools/${var.project_id}.svc.id.goog/subject"

  bucket_access = {
    pdfs    = "ns/arxiv/sa/airflow"
    backups = "ns/arxiv/sa/postgres-backup"
  }
}

resource "google_storage_bucket_iam_member" "workloads" {
  for_each = local.bucket_access

  bucket = google_storage_bucket.this[each.key].name
  role   = "roles/storage.objectUser"
  member = "${local.workload_principal}/${each.value}"

  depends_on = [google_container_cluster.main] # the identity pool is created with the first cluster
}

resource "google_artifact_registry_repository_iam_member" "nodes_pull" {
  repository = google_artifact_registry_repository.images.name
  location   = var.region
  role       = "roles/artifactregistry.reader"
  member     = google_service_account.nodes.member
}

# ---- Harness CI: pushes images using short-lived OIDC tokens ----

locals {
  harness = var.harness_account_id != "" ? 1 : 0
}

resource "google_service_account" "harness_ci" {
  count        = local.harness
  account_id   = "harness-ci"
  display_name = "Harness CI image push"
}

resource "google_artifact_registry_repository_iam_member" "harness_push" {
  count      = local.harness
  repository = google_artifact_registry_repository.images.name
  location   = var.region
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.harness_ci[0].member
}

resource "google_iam_workload_identity_pool" "harness" {
  count                     = local.harness
  workload_identity_pool_id = "harness-pool"
}

resource "google_iam_workload_identity_pool_provider" "harness" {
  count                              = local.harness
  workload_identity_pool_id          = google_iam_workload_identity_pool.harness[0].workload_identity_pool_id
  workload_identity_pool_provider_id = "harness-provider"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.account_id" = "assertion.account_id"
  }
  attribute_condition = "assertion.account_id == '${var.harness_account_id}'"

  oidc {
    issuer_uri = "https://${var.harness_host}/ng/api/oidc/account/${var.harness_account_id}"
  }
}

resource "google_service_account_iam_member" "harness_login" {
  count              = local.harness
  service_account_id = google_service_account.harness_ci[0].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.harness[0].name}/attribute.account_id/${var.harness_account_id}"
}
