data "google_secret_manager_secret" "secrets" {
  for_each  = local.secrets
  project   = var.project_id
  secret_id = "good-runner-${each.value}"
}

removed {
  from = google_secret_manager_secret.secrets
  lifecycle { destroy = false }
}
removed {
  from = google_secret_manager_secret_iam_member.coordinator_accessor
  lifecycle { destroy = false }
}
