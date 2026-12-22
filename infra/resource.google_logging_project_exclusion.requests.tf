resource "google_logging_project_exclusion" "requests" {
  project     = var.project_id
  name        = "good-runner-successful-request-logs"
  description = "Exclude successful request logs for the good-runner coordinator service"
  filter      = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"coordinator\" AND log_id(\"run.googleapis.com/requests\") AND httpRequest.status<400"
}
