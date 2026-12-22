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
  to = google_project_iam_custom_role.deployer
  id = "projects/${var.project_id}/roles/goodRunnerTerraformDeployer"
}

import {
  to = google_project_iam_custom_role.deployer_project_iam
  id = "projects/${var.project_id}/roles/goodRunnerTerraformProjectIam"
}

import {
  to = google_service_account_iam_member.deployer_wif
  id = "projects/${var.project_id}/serviceAccounts/good-runner-deployer@${var.project_id}.iam.gserviceaccount.com roles/iam.workloadIdentityUser principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/github/attribute.repo_event/${var.github_repository}:push"
}

import {
  to = google_service_account_iam_member.planner_wif
  id = "projects/${var.project_id}/serviceAccounts/good-runner-planner@${var.project_id}.iam.gserviceaccount.com roles/iam.workloadIdentityUser principalSet://iam.googleapis.com/projects/${data.google_project.current.number}/locations/global/workloadIdentityPools/github/attribute.repo_event/${var.github_repository}:pull_request"
}

import {
  to = google_kms_key_ring.good_runner
  id = "projects/${var.project_id}/locations/${var.region}/keyRings/good-runner"
}

import {
  to = google_kms_crypto_key.github_app_rsa
  id = "projects/${var.project_id}/locations/${var.region}/keyRings/good-runner/cryptoKeys/github-app-rsa"
}

import {
  to = google_kms_crypto_key.release_ed25519
  id = "projects/${var.project_id}/locations/${var.region}/keyRings/good-runner/cryptoKeys/release-ed25519"
}

import {
  to = google_kms_crypto_key_iam_member.coordinator_github_app_signer
  id = "projects/${var.project_id}/locations/${var.region}/keyRings/good-runner/cryptoKeys/github-app-rsa roles/cloudkms.signerVerifier serviceAccount:good-runner-coordinator@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_kms_crypto_key_iam_member.coordinator_release_viewer
  id = "projects/${var.project_id}/locations/${var.region}/keyRings/good-runner/cryptoKeys/release-ed25519 roles/cloudkms.publicKeyViewer serviceAccount:good-runner-coordinator@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_secret_manager_secret.secrets["github-app-client-secret"]
  id = "projects/${var.project_id}/secrets/good-runner-github-app-client-secret"
}

import {
  to = google_secret_manager_secret.secrets["github-app-webhook-secret"]
  id = "projects/${var.project_id}/secrets/good-runner-github-app-webhook-secret"
}

import {
  to = google_secret_manager_secret.secrets["session-secret"]
  id = "projects/${var.project_id}/secrets/good-runner-session-secret"
}

import {
  to = google_secret_manager_secret.secrets["db-password"]
  id = "projects/${var.project_id}/secrets/good-runner-db-password"
}

import {
  to = google_secret_manager_secret_iam_member.coordinator_accessor["github-app-client-secret"]
  id = "projects/${var.project_id}/secrets/good-runner-github-app-client-secret roles/secretmanager.secretAccessor serviceAccount:good-runner-coordinator@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_secret_manager_secret_iam_member.coordinator_accessor["github-app-webhook-secret"]
  id = "projects/${var.project_id}/secrets/good-runner-github-app-webhook-secret roles/secretmanager.secretAccessor serviceAccount:good-runner-coordinator@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_secret_manager_secret_iam_member.coordinator_accessor["session-secret"]
  id = "projects/${var.project_id}/secrets/good-runner-session-secret roles/secretmanager.secretAccessor serviceAccount:good-runner-coordinator@${var.project_id}.iam.gserviceaccount.com"
}

import {
  to = google_secret_manager_secret_iam_member.coordinator_accessor["db-password"]
  id = "projects/${var.project_id}/secrets/good-runner-db-password roles/secretmanager.secretAccessor serviceAccount:good-runner-coordinator@${var.project_id}.iam.gserviceaccount.com"
}
