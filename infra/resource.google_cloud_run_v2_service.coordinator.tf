resource "google_cloud_run_v2_service" "coordinator" {
  count                = local.coordinator_enabled ? 1 : 0
  project              = var.project_id
  name                 = "coordinator"
  location             = var.region
  ingress              = "INGRESS_TRAFFIC_ALL"
  invoker_iam_disabled = true
  deletion_protection  = false

  scaling {
    min_instance_count = 0
    max_instance_count = 2
  }

  template {
    service_account = google_service_account.accounts["coordinator"].email
    timeout         = "60s"

    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [google_sql_database_instance.postgres.connection_name]
      }
    }

    containers {
      image = var.coordinator_image

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle = true
      }

      volume_mounts {
        name       = "cloudsql"
        mount_path = "/cloudsql"
      }

      env {
        name  = "PUBLIC_BASE_URL"
        value = var.public_base_url
      }

      env {
        name  = "GOOD_RUNNER_SCHEDULER_AUDIENCE"
        value = var.public_base_url
      }

      env {
        name  = "GOOD_RUNNER_SCHEDULER_EMAIL"
        value = google_service_account.accounts["scheduler"].email
      }

      env {
        name  = "GOOD_RUNNER_PILOT_LOGINS"
        value = var.pilot_logins
      }

      env {
        name  = "GOOD_RUNNER_RUNNER_VERSION"
        value = var.runner_version
      }

      env {
        name  = "GOOD_RUNNER_RELEASES_JSON"
        value = var.releases_json
      }

      env {
        name  = "GOOD_RUNNER_LINUX_ARM64_IMAGE"
        value = var.linux_arm64_image
      }

      env {
        name  = "GOOD_RUNNER_LINUX_X64_IMAGE"
        value = var.linux_x64_image
      }

      env {
        name  = "GOOD_RUNNER_MACOS_ARM64_IMAGE"
        value = var.macos_arm64_image
      }

      env {
        name  = "GOOD_RUNNER_WINDOWS_X64_IMAGE"
        value = var.windows_x64_image
      }

      env {
        name  = "CLOUD_SQL_CONNECTION_NAME"
        value = google_sql_database_instance.postgres.connection_name
      }

      env {
        name  = "DB_NAME"
        value = google_sql_database.good_runner.name
      }

      env {
        name  = "DB_USER"
        value = "coordinator"
      }

      env {
        name  = "GITHUB_APP_ID"
        value = var.github_app_id
      }

      env {
        name  = "GITHUB_APP_CLIENT_ID"
        value = var.github_app_client_id
      }

      env {
        name  = "GITHUB_APP_KMS_KEY"
        value = data.google_kms_crypto_key.github_app_rsa.id
      }

      env {
        name  = "RELEASE_KMS_KEY"
        value = data.google_kms_crypto_key.release_ed25519.id
      }

      env {
        name = "GITHUB_APP_CLIENT_SECRET"
        value_source {
          secret_key_ref {
            secret  = data.google_secret_manager_secret.secrets["github-app-client-secret"].secret_id
            version = "latest"
          }
        }
      }

      env {
        name = "GITHUB_APP_WEBHOOK_SECRET"
        value_source {
          secret_key_ref {
            secret  = data.google_secret_manager_secret.secrets["github-app-webhook-secret"].secret_id
            version = "latest"
          }
        }
      }

      env {
        name = "SESSION_SECRET"
        value_source {
          secret_key_ref {
            secret  = data.google_secret_manager_secret.secrets["session-secret"].secret_id
            version = "latest"
          }
        }
      }

      env {
        name = "DB_PASSWORD"
        value_source {
          secret_key_ref {
            secret  = data.google_secret_manager_secret.secrets["db-password"].secret_id
            version = "latest"
          }
        }
      }
    }
  }

  depends_on = [google_project_service.apis["run.googleapis.com"]]
}
