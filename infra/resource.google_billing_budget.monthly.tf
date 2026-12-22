resource "google_billing_budget" "monthly" {
  count           = length(trimspace(var.billing_account)) > 0 ? 1 : 0
  billing_account = trimprefix(trimspace(var.billing_account), "billingAccounts/")
  display_name    = "${var.project_id} monthly alert"

  budget_filter {
    projects = ["projects/${data.google_project.current.number}"]
  }

  amount {
    specified_amount {
      currency_code = "USD"
      units         = tostring(var.monthly_budget_usd)
    }
  }

  threshold_rules {
    threshold_percent = 0.5
  }

  threshold_rules {
    threshold_percent = 0.8
  }

  threshold_rules {
    threshold_percent = 1.0
  }

  depends_on = [google_project_service.apis["billingbudgets.googleapis.com"]]
}
