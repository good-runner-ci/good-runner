resource "google_service_account" "accounts" {
  for_each     = local.service_accounts
  project      = var.project_id
  account_id   = "good-runner-${each.key}"
  display_name = each.value

  depends_on = [google_project_service.apis["iam.googleapis.com"]]
}

resource "google_project_iam_custom_role" "deployer" {
  project     = var.project_id
  role_id     = "goodRunnerTerraformDeployer"
  title       = "Good Runner Terraform Deployer"
  description = "Read-only KMS and Secret Manager metadata plus project read permissions for Terraform."
  permissions = [
    "cloudkms.cryptoKeys.get",
    "cloudkms.cryptoKeys.getIamPolicy",
    "cloudkms.cryptoKeys.list",
    "cloudkms.keyRings.get",
    "cloudkms.keyRings.list",
    "cloudkms.locations.get",
    "cloudkms.locations.list",
    "resourcemanager.projects.get",
    "resourcemanager.projects.getIamPolicy",
    "secretmanager.locations.get",
    "secretmanager.locations.list",
    "secretmanager.secrets.get",
    "secretmanager.secrets.getIamPolicy",
    "secretmanager.secrets.list",
  ]

  depends_on = [google_project_service.apis["iam.googleapis.com"]]
}

resource "google_project_iam_custom_role" "deployer_project_iam" {
  project     = var.project_id
  role_id     = "goodRunnerTerraformProjectIam"
  title       = "Good Runner Terraform Project IAM"
  description = "Project IAM policy write permission, constrained by IAM condition to Terraform-managed roles."
  permissions = [
    "resourcemanager.projects.setIamPolicy",
  ]

  depends_on = [google_project_service.apis["iam.googleapis.com"]]
}

resource "google_project_iam_member" "coordinator_sql" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.accounts["coordinator"].email}"
}

resource "google_project_iam_member" "planner_roles" {
  for_each = toset([
    "roles/viewer",
    "roles/iam.workloadIdentityPoolViewer",
    "roles/secretmanager.viewer",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.accounts["planner"].email}"
}
