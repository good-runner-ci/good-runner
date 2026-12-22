resource "google_artifact_registry_repository" "good_runner" {
  project       = var.project_id
  location      = var.region
  repository_id = "good-runner"
  description   = "Container images for good-runner coordinator."
  format        = "DOCKER"

  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"

    most_recent_versions {
      keep_count = 10
    }
  }

  cleanup_policies {
    id     = "delete-untagged"
    action = "DELETE"

    condition {
      tag_state  = "UNTAGGED"
      older_than = "604800s"
    }
  }

  depends_on = [google_project_service.apis["artifactregistry.googleapis.com"]]
}
