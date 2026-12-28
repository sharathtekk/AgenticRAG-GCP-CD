output "kubectl_login" {
  description = "Command that configures kubectl."
  value       = "gcloud container clusters get-credentials ${google_container_cluster.main.name} --zone ${var.zone} --project ${var.project_id}"
}

output "image_registry" {
  value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "buckets" {
  value = { for name, bucket in google_storage_bucket.this : name => bucket.name }
}

output "dns_records" {
  description = "Create these at your DNS provider."
  value = concat(
    [for host in values(local.hosts) : {
      name = host, type = "A", value = google_compute_global_address.gateway[0].address
    }],
    [for auth in google_certificate_manager_dns_authorization.this : {
      name = auth.dns_resource_record[0].name, type = auth.dns_resource_record[0].type, value = auth.dns_resource_record[0].data
    }],
  )
}

output "harness_gcp_connector" {
  description = "Values for the OIDC GCP connector in Harness."
  value = local.harness == 0 ? null : {
    project_number   = data.google_project.this.number
    workload_pool_id = google_iam_workload_identity_pool.harness[0].workload_identity_pool_id
    provider_id      = google_iam_workload_identity_pool_provider.harness[0].workload_identity_pool_provider_id
    service_account  = google_service_account.harness_ci[0].email
  }
}
