# Cluster add-ons. Separate from ../infra because the Helm provider needs an existing cluster.
terraform {
  required_version = ">= 1.11"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.3"
    }
  }

  # terraform init -backend-config="bucket=<project_id>-tfstate"
  backend "gcs" {
    prefix = "platform"
  }
}

variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "zone" {
  description = "Zone of the cluster."
  type        = string
  default     = "us-central1-a"
}

variable "harness_account_id" {
  description = "Harness account ID. Leave empty to skip the delegate."
  type        = string
  default     = ""
}

variable "harness_host" {
  description = "Harness hostname for your cluster."
  type        = string
  default     = "app.harness.io"
}

provider "google" {
  project = var.project_id
}

data "google_client_config" "this" {}

data "google_container_cluster" "main" {
  name     = "arxiv"
  location = var.zone
}

provider "helm" {
  kubernetes = {
    host                   = "https://${data.google_container_cluster.main.endpoint}"
    token                  = data.google_client_config.this.access_token
    cluster_ca_certificate = base64decode(data.google_container_cluster.main.master_auth[0].cluster_ca_certificate)
  }
}

locals {
  delegate_name = "gke-arxiv"
}

resource "helm_release" "external_secrets" {
  name             = "external-secrets"
  namespace        = "external-secrets"
  create_namespace = true
  repository       = "https://charts.external-secrets.io"
  chart            = "external-secrets"
  version          = "2.15.0"
}

# Namespaces, secret store, storage class and the delegate's permissions
resource "helm_release" "platform_config" {
  name      = "platform-config"
  namespace = "external-secrets"
  chart     = "${path.module}/charts/platform-config"

  values = [yamlencode({
    projectId = var.project_id
    harness = {
      enabled      = var.harness_account_id != ""
      delegateName = local.delegate_name
    }
  })]

  depends_on = [helm_release.external_secrets]
}

resource "helm_release" "harness_delegate" {
  count      = var.harness_account_id != "" ? 1 : 0
  name       = local.delegate_name
  namespace  = "harness-delegate"
  repository = "https://app.harness.io/storage/harness-download/delegate-helm-chart/"
  chart      = "harness-delegate-ng"
  version    = "1.0.35"
  timeout    = 600

  values = [yamlencode({
    delegateName          = local.delegate_name
    accountId             = var.harness_account_id
    managerEndpoint       = "https://${var.harness_host}"
    existingDelegateToken = "harness-delegate-token"
    upgrader              = { existingUpgraderToken = "harness-upgrader-token" }
    # Default is CLUSTER_ADMIN. This names an empty role instead; the real, namespace-limited
    # permissions are in charts/platform-config.
    k8sPermissionsType = "harness-delegate-local"
    deploymentStrategy = "Recreate" # no room on the node for two delegates during an update
    resources = {
      requests = { cpu = "500m", memory = "2Gi" }
      limits   = { memory = "2Gi" }
    }
  })]

  depends_on = [helm_release.platform_config]
}
