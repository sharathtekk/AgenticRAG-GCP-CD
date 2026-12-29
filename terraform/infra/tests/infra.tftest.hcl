# Runs against a mock provider: terraform test. Needs no credentials and creates nothing.
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "123456789" }
  }
  mock_resource "google_certificate_manager_dns_authorization" {
    defaults = {
      dns_resource_record = [{ name = "_acme.example.com.", type = "CNAME", data = "x.authorize.certificatemanager.goog." }]
    }
  }
  mock_resource "google_service_account" {
    defaults = {
      name   = "projects/demo/serviceAccounts/sa@demo.iam.gserviceaccount.com"
      member = "serviceAccount:sa@demo.iam.gserviceaccount.com"
    }
  }
}

variables {
  project_id  = "demo"
  admin_cidrs = ["203.0.113.7/32"]
  # Override a local terraform.tfvars, which terraform test also loads
  billing_account    = ""
  domain             = ""
  harness_account_id = ""
  running            = true
}

run "minimal" {
  assert {
    condition     = length(google_compute_global_address.gateway) == 0 && length(google_billing_budget.this) == 0 && length(google_service_account.harness_ci) == 0
    error_message = "Optional features must stay off by default."
  }
  assert {
    condition     = alltrue([for pool in google_container_node_pool.this : pool.node_count == 1])
    error_message = "Both pools should run one node."
  }
}

run "everything_enabled_but_stopped" {
  variables {
    running            = false
    domain             = "example.com"
    allowed_users      = ["someone@example.com"]
    harness_account_id = "acct"
    billing_account    = "000000-000000-000000"
  }
  assert {
    condition     = alltrue([for pool in google_container_node_pool.this : pool.node_count == 0])
    error_message = "running = false must scale both pools to zero."
  }
  assert {
    condition     = length(output.dns_records) == 4 && output.harness_gcp_connector.project_number == "123456789"
    error_message = "Expected an A record and a validation record per host, plus the connector values."
  }
  assert {
    condition     = google_iam_workload_identity_pool_provider.harness[0].attribute_condition == "assertion.account_id == 'acct'"
    error_message = "Image push must be limited to this Harness account."
  }
}

run "rejects_open_kubernetes_api" {
  command = plan
  variables {
    admin_cidrs = ["0.0.0.0/0"]
  }
  expect_failures = [var.admin_cidrs]
}
