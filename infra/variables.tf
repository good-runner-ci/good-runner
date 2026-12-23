variable "project_id" {
  description = "Dedicated Google Cloud project ID for good-runner."
  type        = string
  nullable    = false
  default     = "good-runner-prod"
}

variable "region" {
  description = "Primary Google Cloud region for Cloud Run, Cloud SQL, Artifact Registry, KMS, and Scheduler."
  type        = string
  nullable    = false
  default     = "us-central1"
}

variable "github_repository" {
  description = "GitHub repository (owner/name) permitted to authenticate via Workload Identity Federation."
  type        = string
  nullable    = false
  default     = "good-runner-ci/good-runner"
}

variable "coordinator_image" {
  description = "Published container image digest for the coordinator Cloud Run service. Empty skips deploying the service."
  type        = string
  nullable    = false
  default     = ""
}

variable "enable_coordinator" {
  description = "Deploy the coordinator once its real credentials, database user and image inputs are ready."
  type        = bool
  default     = false
}

variable "public_base_url" {
  description = "Public base URL for the coordinator service (for example, https://goodrunner.dev)."
  type        = string
  nullable    = false
  default     = "https://goodrunner.dev"
}

variable "github_app_id" {
  description = "Numeric GitHub App ID for goodrunner-app."
  type        = string
  nullable    = false
  default     = ""
}

variable "github_app_client_id" {
  description = "OAuth Client ID for goodrunner-app."
  type        = string
  nullable    = false
  default     = ""
}

variable "pilot_logins" {
  description = "Comma-separated GitHub logins allowed to participate in the pilot."
  type        = string
  default     = ""
}

variable "releases_json" {
  description = "Platform-keyed signed agent update metadata."
  type        = string
  default     = ""
}

variable "runner_version" {
  description = "GitHub runner version offered to machines; update when GitHub raises its minimum accepted version."
  type        = string
  default     = "2.339.1"
}

variable "linux_arm64_image" {
  description = "Digest-pinned Linux arm64 runner image."
  type        = string
  default     = ""
}

variable "linux_x64_image" {
  description = "Digest-pinned Linux x64 runner image."
  type        = string
  default     = ""
}

variable "windows_x64_image" {
  description = "Digest-pinned Windows x64 job image; empty disables Windows container leases."
  type        = string
  default     = ""
}

variable "macos_arm64_image" {
  description = "Digest-pinned macOS arm64 recipe; empty disables macOS leases."
  type        = string
  default     = ""
}

variable "db_deletion_protection" {
  description = "Whether Cloud SQL deletion protection is enabled."
  type        = bool
  nullable    = false
  default     = false
}

variable "custom_domain_enabled" {
  description = "Enable Cloud Run domain mapping and DNS records for goodrunner.dev after registrar NS delegation and domain verification."
  type        = bool
  nullable    = false
  default     = false
}
