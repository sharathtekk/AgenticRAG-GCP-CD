resource "google_service_account" "nodes" {
  account_id   = "arxiv-gke-nodes"
  display_name = "GKE nodes"
}

resource "google_project_iam_member" "nodes" {
  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = google_service_account.nodes.member
}

resource "google_container_cluster" "main" {
  name     = "arxiv"
  location = var.zone # zonal: the management fee is covered by the GKE free tier credit

  network    = google_compute_network.main.id
  subnetwork = google_compute_subnetwork.main.id

  # Node pools are managed separately below
  remove_default_node_pool = true
  initial_node_count       = 1
  node_config {
    service_account = google_service_account.nodes.email
  }

  deletion_protection = false               # portfolio cluster, meant to be easy to tear down
  datapath_provider   = "ADVANCED_DATAPATH" # Dataplane V2, which enforces NetworkPolicy

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes = true
  }

  master_authorized_networks_config {
    dynamic "cidr_blocks" {
      for_each = var.admin_cidrs
      content {
        cidr_block = cidr_blocks.value
      }
    }
  }

  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  gateway_api_config {
    channel = "CHANNEL_STANDARD"
  }

  addons_config {
    gcs_fuse_csi_driver_config {
      enabled = true
    }
  }

  release_channel {
    channel = "REGULAR"
  }

  lifecycle {
    # Describes only the temporary default pool, which no longer exists after creation
    ignore_changes = [node_config]
  }

  depends_on = [google_project_iam_member.nodes]
}

locals {
  node_pools = {
    # Databases, API, UI, operators
    main = { spot = false, labels = { pool = "main" } }
    # Ollama and Airflow: both tolerate being interrupted
    batch = { spot = true, labels = { pool = "batch" } }
  }
}

resource "google_container_node_pool" "this" {
  for_each = local.node_pools

  name       = each.key
  cluster    = google_container_cluster.main.id
  node_count = var.running ? 1 : 0

  node_config {
    machine_type    = var.machine_type
    spot            = each.value.spot
    disk_type       = "pd-balanced"
    disk_size_gb    = 50
    service_account = google_service_account.nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    labels          = each.value.labels

    dynamic "taint" {
      for_each = each.value.spot ? [1] : []
      content {
        key    = "pool"
        value  = each.key
        effect = "NO_SCHEDULE"
      }
    }

    linux_node_config {
      sysctls = {
        "vm.max_map_count" = "262144" # required by OpenSearch
      }
    }

    shielded_instance_config {
      enable_secure_boot = true
    }

    workload_metadata_config {
      mode = "GKE_METADATA"
    }
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  # Replace nodes in place so upgrades never need a third VM (stays within 8 vCPUs)
  upgrade_settings {
    max_surge       = 0
    max_unavailable = 1
  }
}
