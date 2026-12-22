output "project_id" {
  description = "Google Cloud project ID."
  value       = var.project_id
}

output "artifact_registry_repository" {
  description = "Artifact Registry Docker repository URL."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.good_runner.repository_id}"
}

output "cloud_sql_connection_name" {
  description = "Cloud SQL instance connection name."
  value       = google_sql_database_instance.postgres.connection_name
}

output "coordinator_url" {
  description = "Deployed coordinator Cloud Run URL, or null when no image is supplied."
  value       = local.coordinator_enabled ? google_cloud_run_v2_service.coordinator[0].uri : null
}

output "kms_key_ring" {
  description = "KMS key ring resource ID."
  value       = data.google_kms_key_ring.good_runner.id
}

output "github_app_kms_key" {
  description = "KMS crypto key resource ID for the imported GitHub App RSA key."
  value       = data.google_kms_crypto_key.github_app_rsa.id
}

output "release_kms_key" {
  description = "KMS crypto key resource ID for the Ed25519 release signing key."
  value       = data.google_kms_crypto_key.release_ed25519.id
}

output "wif_provider" {
  description = "Workload Identity Federation provider resource name for GitHub Actions."
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "deployer_service_account" {
  description = "Deployer service account email for GitHub Actions."
  value       = google_service_account.accounts["deployer"].email
}

output "planner_service_account" {
  description = "Read-only planner service account email for GitHub Actions pull requests."
  value       = google_service_account.accounts["planner"].email
}

output "dns_name_servers" {
  description = "Cloud DNS nameservers to configure at the goodrunner.dev registrar."
  value       = google_dns_managed_zone.goodrunner_dev.name_servers
}
