# Address, certificate and sign-in list for the public URLs. The load balancer itself comes from
# the Gateway in the app Helm chart, so nothing is reachable until that is deployed with IAP on.
locals {
  hosts = var.domain == "" ? {} : { for name in ["app", "api"] : name => "${name}.${var.domain}" }
}

resource "google_compute_global_address" "gateway" {
  count = var.domain == "" ? 0 : 1
  name  = "arxiv-gateway"
}

resource "google_certificate_manager_dns_authorization" "this" {
  for_each = local.hosts
  name     = "arxiv-${each.key}"
  domain   = each.value
}

resource "google_certificate_manager_certificate" "this" {
  count = var.domain == "" ? 0 : 1
  name  = "arxiv"

  managed {
    domains            = values(local.hosts)
    dns_authorizations = [for auth in google_certificate_manager_dns_authorization.this : auth.id]
  }
}

resource "google_certificate_manager_certificate_map" "this" {
  count = var.domain == "" ? 0 : 1
  name  = "arxiv"
}

resource "google_certificate_manager_certificate_map_entry" "this" {
  for_each     = local.hosts
  name         = "arxiv-${each.key}"
  map          = google_certificate_manager_certificate_map.this[0].name
  hostname     = each.value
  certificates = [google_certificate_manager_certificate.this[0].id]
}

resource "google_iap_web_iam_member" "users" {
  for_each = toset(var.allowed_users)
  project  = var.project_id
  role     = "roles/iap.httpsResourceAccessor"
  member   = "user:${each.value}"
}
