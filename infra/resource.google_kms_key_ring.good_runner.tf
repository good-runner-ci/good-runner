data "google_kms_key_ring" "good_runner" {
  project  = var.project_id
  name     = "good-runner"
  location = var.region
}

data "google_kms_crypto_key" "github_app_rsa" {
  name     = "github-app-rsa"
  key_ring = data.google_kms_key_ring.good_runner.id
}

data "google_kms_crypto_key" "release_ed25519" {
  name     = "release-ed25519"
  key_ring = data.google_kms_key_ring.good_runner.id
}

removed {
  from = google_kms_key_ring.good_runner
  lifecycle { destroy = false }
}
removed {
  from = google_kms_crypto_key.github_app_rsa
  lifecycle { destroy = false }
}
removed {
  from = google_kms_crypto_key.release_ed25519
  lifecycle { destroy = false }
}
removed {
  from = google_kms_crypto_key_iam_member.coordinator_github_app_signer
  lifecycle { destroy = false }
}
removed {
  from = google_kms_crypto_key_iam_member.coordinator_release_viewer
  lifecycle { destroy = false }
}
