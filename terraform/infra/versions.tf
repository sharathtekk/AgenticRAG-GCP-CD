terraform {
  required_version = ">= 1.11"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }
  }

  # terraform init -backend-config="bucket=<project_id>-tfstate"
  backend "gcs" {
    prefix = "infra"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region

  # The billing budget API needs a quota project when using personal credentials
  user_project_override = true
  billing_project       = var.project_id
}

data "google_project" "this" {}
