import {
  to = google_iam_workload_identity_pool.github
  id = "projects/${var.project_id}/locations/global/workloadIdentityPools/github"
}

import {
  to = google_iam_workload_identity_pool_provider.github
  id = "projects/${var.project_id}/locations/global/workloadIdentityPools/github/providers/github"
}

import {
  to = google_service_account.accounts["coordinator"]
  id = "projects/${var.project_id}/serviceAccounts/good-runner-coordinator@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_service_account.accounts["deployer"]
  id = "projects/${var.project_id}/serviceAccounts/good-runner-deployer@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_service_account.accounts["planner"]
  id = "projects/${var.project_id}/serviceAccounts/good-runner-planner@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_service_account_iam_member.deployer_wif
  id = "projects/${var.project_id}/serviceAccounts/good-runner-deployer@${var.project_id}.iam.gserviceaccount.com roles/iam.workloadIdentityUser principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/github/attribute.repo_event/${var.github_repository}:push"
}

import {
  to = google_service_account_iam_member.planner_wif
  id = "projects/${var.project_id}/serviceAccounts/good-runner-planner@${var.project_id}.iam.gserviceaccount.com roles/iam.workloadIdentityUser principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/github/attribute.repo_event/${var.github_repository}:pull_request"
}
