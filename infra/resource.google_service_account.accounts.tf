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
  description = "Least-privilege KMS, Secret Manager, IAM, and Budget permissions for Terraform without secret read or KMS signing."
  permissions = [
    "billing.budgets.create",
    "billing.budgets.delete",
    "billing.budgets.get",
    "billing.budgets.list",
    "billing.budgets.update",
    "cloudkms.cryptoKeys.create",
    "cloudkms.cryptoKeys.get",
    "cloudkms.cryptoKeys.getIamPolicy",
    "cloudkms.cryptoKeys.list",
    "cloudkms.cryptoKeys.setIamPolicy",
    "cloudkms.cryptoKeys.update",
    "cloudkms.keyRings.create",
    "cloudkms.keyRings.get",
    "cloudkms.keyRings.list",
    "cloudkms.locations.get",
    "cloudkms.locations.list",
    "resourcemanager.projects.get",
    "resourcemanager.projects.getIamPolicy",
    "resourcemanager.projects.setIamPolicy",
    "secretmanager.locations.get",
    "secretmanager.locations.list",
    "secretmanager.secrets.create",
    "secretmanager.secrets.delete",
    "secretmanager.secrets.get",
    "secretmanager.secrets.getIamPolicy",
    "secretmanager.secrets.list",
    "secretmanager.secrets.setIamPolicy",
    "secretmanager.secrets.update",
  ]

  depends_on = [google_project_service.apis["iam.googleapis.com"]]
}

resource "google_project_iam_member" "coordinator_sql" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.accounts["coordinator"].email}"
}

resource "google_project_iam_member" "deployer_custom_role" {
  project = var.project_id
  role    = google_project_iam_custom_role.deployer.name
  member  = "serviceAccount:${google_service_account.accounts["deployer"].email}"
}

resource "google_project_iam_member" "deployer_roles" {
  for_each = toset([
    "roles/artifactregistry.repoAdmin",
    "roles/artifactregistry.writer",
    "roles/cloudscheduler.admin",
    "roles/cloudsql.admin",
    "roles/dns.admin",
    "roles/iam.serviceAccountAdmin",
    "roles/iam.serviceAccountUser",
    "roles/iam.workloadIdentityPoolAdmin",
    "roles/logging.configWriter",
    "roles/run.admin",
    "roles/serviceusage.serviceUsageAdmin",
  ])
  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.accounts["deployer"].email}"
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
