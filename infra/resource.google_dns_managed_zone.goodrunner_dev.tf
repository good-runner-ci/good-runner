resource "google_dns_managed_zone" "goodrunner_dev" {
  project     = var.project_id
  name        = "goodrunner-dev"
  dns_name    = "goodrunner.dev."
  description = "Public DNS zone for goodrunner.dev."
  visibility  = "public"

  # The registrar publishes this zone's key as the DS record for goodrunner.dev.
  dnssec_config {
    state         = "on"
    non_existence = "nsec3"
  }

  depends_on = [google_project_service.apis["dns.googleapis.com"]]
}

resource "google_cloud_run_domain_mapping" "coordinator" {
  count    = local.coordinator_enabled && var.custom_domain_enabled ? 1 : 0
  project  = var.project_id
  location = var.region
  name     = "goodrunner.dev"

  metadata {
    namespace = var.project_id
  }

  spec {
    route_name = google_cloud_run_v2_service.coordinator[0].name
  }

  depends_on = [google_project_service.apis["run.googleapis.com"]]
}

resource "google_dns_record_set" "coordinator_a" {
  count        = local.coordinator_enabled && var.custom_domain_enabled ? 1 : 0
  project      = var.project_id
  managed_zone = google_dns_managed_zone.goodrunner_dev.name
  name         = google_dns_managed_zone.goodrunner_dev.dns_name
  type         = "A"
  ttl          = 300
  rrdatas = [
    for r in google_cloud_run_domain_mapping.coordinator[0].status[0].resource_records : r.rrdata
    if r.type == "A"
  ]
}

resource "google_dns_record_set" "coordinator_aaaa" {
  count        = local.coordinator_enabled && var.custom_domain_enabled ? 1 : 0
  project      = var.project_id
  managed_zone = google_dns_managed_zone.goodrunner_dev.name
  name         = google_dns_managed_zone.goodrunner_dev.dns_name
  type         = "AAAA"
  ttl          = 300
  rrdatas = [
    for r in google_cloud_run_domain_mapping.coordinator[0].status[0].resource_records : r.rrdata
    if r.type == "AAAA"
  ]
}
