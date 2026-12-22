resource "google_kms_key_ring" "good_runner" {
  project  = var.project_id
  name     = "good-runner"
  location = var.region

  depends_on = [google_project_service.apis["cloudkms.googleapis.com"]]
}

resource "google_kms_crypto_key" "github_app_rsa" {
  name                          = "github-app-rsa"
  key_ring                      = google_kms_key_ring.good_runner.id
  purpose                       = "ASYMMETRIC_SIGN"
  import_only                   = true
  skip_initial_version_creation = true

  version_template {
    algorithm        = "RSA_SIGN_PKCS1_2048_SHA256"
    protection_level = "SOFTWARE"
  }
}

resource "google_kms_crypto_key" "release_ed25519" {
  name     = "release-ed25519"
  key_ring = google_kms_key_ring.good_runner.id
  purpose  = "ASYMMETRIC_SIGN"

  version_template {
    algorithm        = "EC_SIGN_ED25519"
    protection_level = "SOFTWARE"
  }
}

resource "google_kms_crypto_key_iam_member" "coordinator_github_app_signer" {
  crypto_key_id = google_kms_crypto_key.github_app_rsa.id
  role          = "roles/cloudkms.signerVerifier"
  member        = "serviceAccount:${google_service_account.accounts["coordinator"].email}"
}

resource "google_kms_crypto_key_iam_member" "coordinator_release_viewer" {
  crypto_key_id = google_kms_crypto_key.release_ed25519.id
  role          = "roles/cloudkms.publicKeyViewer"
  member        = "serviceAccount:${google_service_account.accounts["coordinator"].email}"
}

resource "google_kms_crypto_key_iam_member" "deployer_release_signer" {
  crypto_key_id = google_kms_crypto_key.release_ed25519.id
  role          = "roles/cloudkms.signerVerifier"
  member        = "serviceAccount:${google_service_account.accounts["deployer"].email}"
}
