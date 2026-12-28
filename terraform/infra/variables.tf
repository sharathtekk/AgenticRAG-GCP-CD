variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "region" {
  description = "GCP region."
  type        = string
  default     = "us-central1"
}

variable "zone" {
  description = "Zone for the cluster. Persistent disks live here too, so changing it later loses data."
  type        = string
  default     = "us-central1-a"
}

variable "running" {
  description = "Set to false to scale both node pools to zero and stop paying for VMs. Disks are kept."
  type        = bool
  default     = true
}

variable "machine_type" {
  description = "Machine type for both node pools."
  type        = string
  default     = "e2-standard-4"
}

variable "admin_cidrs" {
  description = "Public IP ranges allowed to reach the Kubernetes API, for example [\"203.0.113.7/32\"]."
  type        = list(string)

  validation {
    condition     = length(var.admin_cidrs) > 0 && !contains(var.admin_cidrs, "0.0.0.0/0")
    error_message = "Give at least one range, and do not open the Kubernetes API to the whole internet."
  }
}

variable "domain" {
  description = "Domain for app.<domain> and api.<domain>. Leave empty to skip the public edge."
  type        = string
  default     = ""
}

variable "allowed_users" {
  description = "Google account emails allowed through IAP."
  type        = list(string)
  default     = []
}

variable "harness_account_id" {
  description = "Harness account ID. Leave empty until the account exists."
  type        = string
  default     = ""
}

variable "harness_host" {
  description = "Harness hostname for your cluster (Account Settings > Account Details), for example app.harness.io or app3.harness.io."
  type        = string
  default     = "app.harness.io"
}

variable "billing_account" {
  description = "Billing account ID for the budget. Leave empty to skip the budget."
  type        = string
  default     = ""
}

variable "monthly_budget" {
  description = "Monthly budget in the billing account's currency."
  type        = number
  default     = 100
}
