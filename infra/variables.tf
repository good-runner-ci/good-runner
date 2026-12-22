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

variable "billing_account" {
  description = "Billing account ID (XXXXXX-XXXXXX-XXXXXX) for the $100/month budget alert. Leave empty to skip budget creation."
  type        = string
  nullable    = false
  default     = ""
}

variable "github_repository" {
  description = "GitHub repository (owner/name) permitted to authenticate via Workload Identity Federation."
  type        = string
  nullable    = false
  default     = "jwaldrip/good-runner"
}

variable "coordinator_image" {
  description = "Published container image digest for the coordinator Cloud Run service. Empty skips deploying the service."
  type        = string
  nullable    = false
  default     = ""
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

variable "db_deletion_protection" {
  description = "Whether Cloud SQL deletion protection is enabled."
  type        = bool
  nullable    = false
  default     = false
}

variable "monthly_budget_usd" {
  description = "Monthly budget alert threshold in USD."
  type        = number
  nullable    = false
  default     = 100
}

variable "custom_domain_enabled" {
  description = "Enable Cloud Run domain mapping and DNS records for goodrunner.dev after registrar NS delegation and domain verification."
  type        = bool
  nullable    = false
  default     = false
}
