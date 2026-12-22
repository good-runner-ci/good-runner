locals {
  coordinator_enabled = var.enable_coordinator && length(trimspace(var.coordinator_image)) > 0

  service_accounts = {
    coordinator = "Cloud Run runtime identity for good-runner coordinator"
    deployer    = "GitHub Actions CI/CD deployer for good-runner"
    planner     = "GitHub Actions PR read-only Terraform planner for good-runner"
    scheduler   = "Cloud Scheduler invoker for coordinator periodic sweep"
  }

  secrets = toset([
    "github-app-client-secret",
    "github-app-webhook-secret",
    "session-secret",
    "db-password",
  ])

  apis = toset([
    "artifactregistry.googleapis.com",
    "billingbudgets.googleapis.com",
    "cloudkms.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "cloudscheduler.googleapis.com",
    "dns.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    "sqladmin.googleapis.com",
    "sts.googleapis.com",
  ])
}
