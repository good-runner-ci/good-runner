resource "google_cloud_scheduler_job" "sweep" {
  count       = local.coordinator_enabled ? 1 : 0
  project     = var.project_id
  region      = var.region
  name        = "good-runner-sweep"
  description = "Periodic coordinator sweep for expired leases and offline machines."
  schedule    = "* * * * *"
  time_zone   = "Etc/UTC"

  http_target {
    http_method = "POST"
    uri         = "${google_cloud_run_v2_service.coordinator[0].uri}/internal/sweep"

    oidc_token {
      service_account_email = google_service_account.accounts["scheduler"].email
      audience              = google_cloud_run_v2_service.coordinator[0].uri
    }
  }

  depends_on = [google_project_service.apis["cloudscheduler.googleapis.com"]]
}
