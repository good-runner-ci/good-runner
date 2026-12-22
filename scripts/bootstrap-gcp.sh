#!/usr/bin/env bash
set +x
set -euo pipefail

REPO="${GITHUB_REPOSITORY:-jwaldrip/good-runner}"
REGION="${GCP_REGION:-us-central1}"
PROJECT_ID="${GCP_PROJECT_ID:-good-runner-prod}"
BILLING_ACCOUNT="${GCP_BILLING_ACCOUNT:-}"

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

require_cmd gcloud
require_cmd gh

if ! gcloud auth list --filter=status:ACTIVE --format="value(account)" | grep -q .; then
  echo "No active gcloud account. Run: gcloud auth login" >&2
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  echo "GitHub CLI is not authenticated. Run: gh auth login" >&2
  exit 1
fi

# 1. Select billing account
if [[ -z "$BILLING_ACCOUNT" ]]; then
  echo "Available open billing accounts:"
  gcloud billing accounts list --filter=open=true --format="table(name.basename(),displayName)"
  printf "Enter Billing Account ID (XXXXXX-XXXXXX-XXXXXX): "
  read -r BILLING_ACCOUNT
fi
BILLING_ACCOUNT="${BILLING_ACCOUNT#billingAccounts/}"
if [[ ! "$BILLING_ACCOUNT" =~ ^[[:alnum:]]{6}-[[:alnum:]]{6}-[[:alnum:]]{6}$ ]]; then
  echo "Invalid billing account format: $BILLING_ACCOUNT" >&2
  exit 1
fi

# 2. Resolve project ID (handle taken IDs)
while true; do
  if gcloud projects describe "$PROJECT_ID" >/dev/null 2>&1; then
    echo "Project '$PROJECT_ID' is already accessible in your account and will be reused."
    break
  fi
  printf "Project ID [%s] (Press Enter to use or type another): " "$PROJECT_ID"
  read -r custom_project
  if [[ -n "$custom_project" ]]; then
    PROJECT_ID="$custom_project"
    continue
  fi
  if gcloud projects create "$PROJECT_ID" --name="good-runner" --quiet 2>/dev/null; then
    echo "Created project '$PROJECT_ID'."
    break
  else
    echo "Project ID '$PROJECT_ID' is taken or unavailable."
    PROJECT_ID="good-runner-$(date +%y%m%d%H%M)"
  fi
done

STATE_BUCKET="${PROJECT_ID}-tfstate"
DEPLOYER_SA="good-runner-deployer@${PROJECT_ID}.iam.gserviceaccount.com"
PLANNER_SA="good-runner-planner@${PROJECT_ID}.iam.gserviceaccount.com"

echo ""
echo "Bootstrap plan for ${REPO}:"
echo "  Project ID:       ${PROJECT_ID}"
echo "  Region:           ${REGION}"
echo "  Billing Account:  ${BILLING_ACCOUNT}"
echo "  TF State Bucket:  gs://${STATE_BUCKET}"
echo "  WIF Pool/Prov:    github / github"
echo "  Custom Role:      goodRunnerTerraformDeployer (no secret read, no KMS sign)"
echo "  Service Accounts: ${DEPLOYER_SA}, ${PLANNER_SA}"
echo "  GitHub Repo Vars: GCP_PROJECT_ID, GCP_REGION, GCP_TFSTATE_BUCKET, GCP_WIF_PROVIDER,"
echo "                    GCP_DEPLOY_SERVICE_ACCOUNT, GCP_PLAN_SERVICE_ACCOUNT, GCP_BILLING_ACCOUNT"
echo ""
printf "Press Enter to apply, or Ctrl-C to abort: "
read -r _

# 3. Ensure project exists and billing is linked
if ! gcloud projects describe "$PROJECT_ID" >/dev/null 2>&1; then
  gcloud projects create "$PROJECT_ID" --name="good-runner" --quiet
fi
gcloud billing projects link "$PROJECT_ID" --billing-account="$BILLING_ACCOUNT" --quiet

# 4. Enable bootstrap APIs
gcloud services enable \
  iam.googleapis.com \
  iamcredentials.googleapis.com \
  sts.googleapis.com \
  cloudresourcemanager.googleapis.com \
  storage.googleapis.com \
  serviceusage.googleapis.com \
  billingbudgets.googleapis.com \
  --project="$PROJECT_ID" \
  --quiet

PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format="value(projectNumber)")"

# 5. Create Terraform state bucket (idempotent)
if ! gcloud storage buckets describe "gs://${STATE_BUCKET}" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://${STATE_BUCKET}" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --uniform-bucket-level-access \
    --quiet
fi
gcloud storage buckets update "gs://${STATE_BUCKET}" --versioning --quiet

# 6. Create WIF pool and OIDC provider (idempotent)
if ! gcloud iam workload-identity-pools describe "github" --project="$PROJECT_ID" --location="global" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools create "github" \
    --project="$PROJECT_ID" \
    --location="global" \
    --display-name="GitHub Actions" \
    --description="Workload Identity Pool for ${REPO} GitHub Actions." \
    --quiet
fi

CONDITION="assertion.repository == '${REPO}' && (assertion.event_name == 'pull_request' || (assertion.event_name == 'push' && assertion.ref == 'refs/heads/main'))"
MAPPING="google.subject=assertion.sub,attribute.actor=assertion.actor,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner,attribute.ref=assertion.ref,attribute.event_name=assertion.event_name,attribute.repo_event=assertion.repository + ':' + assertion.event_name"

if ! gcloud iam workload-identity-pools providers describe "github" \
  --project="$PROJECT_ID" --location="global" --workload-identity-pool="github" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools providers create-oidc "github" \
    --project="$PROJECT_ID" \
    --location="global" \
    --workload-identity-pool="github" \
    --display-name="GitHub Actions OIDC" \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="$MAPPING" \
    --attribute-condition="$CONDITION" \
    --quiet
fi

# 7. Create deployer and planner service accounts (idempotent)
if ! gcloud iam service-accounts describe "$DEPLOYER_SA" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam service-accounts create "good-runner-deployer" \
    --project="$PROJECT_ID" \
    --display-name="GitHub Actions CI/CD deployer for good-runner" \
    --quiet
fi

if ! gcloud iam service-accounts describe "$PLANNER_SA" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam service-accounts create "good-runner-planner" \
    --project="$PROJECT_ID" \
    --display-name="GitHub Actions PR read-only Terraform planner for good-runner" \
    --quiet
fi

# 8. Bind WIF identities
gcloud iam service-accounts add-iam-policy-binding "$DEPLOYER_SA" \
  --project="$PROJECT_ID" \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/attribute.repo_event/${REPO}:push" \
  --quiet >/dev/null

gcloud iam service-accounts add-iam-policy-binding "$PLANNER_SA" \
  --project="$PROJECT_ID" \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/attribute.repo_event/${REPO}:pull_request" \
  --quiet >/dev/null

# 9. Create least-privilege custom role for Terraform deployer (no secret read, no KMS sign)
CUSTOM_ROLE_ID="goodRunnerTerraformDeployer"
CUSTOM_PERMS="billing.budgets.create,billing.budgets.delete,billing.budgets.get,billing.budgets.list,billing.budgets.update,cloudkms.cryptoKeys.create,cloudkms.cryptoKeys.get,cloudkms.cryptoKeys.getIamPolicy,cloudkms.cryptoKeys.list,cloudkms.cryptoKeys.setIamPolicy,cloudkms.cryptoKeys.update,cloudkms.keyRings.create,cloudkms.keyRings.get,cloudkms.keyRings.list,cloudkms.locations.get,cloudkms.locations.list,resourcemanager.projects.get,resourcemanager.projects.getIamPolicy,resourcemanager.projects.setIamPolicy,secretmanager.locations.get,secretmanager.locations.list,secretmanager.secrets.create,secretmanager.secrets.delete,secretmanager.secrets.get,secretmanager.secrets.getIamPolicy,secretmanager.secrets.list,secretmanager.secrets.setIamPolicy,secretmanager.secrets.update"

if ! gcloud iam roles describe "$CUSTOM_ROLE_ID" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam roles create "$CUSTOM_ROLE_ID" \
    --project="$PROJECT_ID" \
    --title="Good Runner Terraform Deployer" \
    --description="Least-privilege KMS, Secret Manager, IAM, and Budget permissions for Terraform without secret read or KMS signing." \
    --permissions="$CUSTOM_PERMS" \
    --quiet
else
  gcloud iam roles update "$CUSTOM_ROLE_ID" \
    --project="$PROJECT_ID" \
    --permissions="$CUSTOM_PERMS" \
    --quiet
fi

# 10. Grant deployer and planner roles
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${DEPLOYER_SA}" \
  --role="projects/${PROJECT_ID}/roles/${CUSTOM_ROLE_ID}" \
  --quiet >/dev/null

for role in \
  roles/artifactregistry.repoAdmin \
  roles/artifactregistry.writer \
  roles/cloudscheduler.admin \
  roles/cloudsql.admin \
  roles/dns.admin \
  roles/iam.serviceAccountAdmin \
  roles/iam.serviceAccountUser \
  roles/iam.workloadIdentityPoolAdmin \
  roles/logging.configWriter \
  roles/run.admin \
  roles/serviceusage.serviceUsageAdmin; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${DEPLOYER_SA}" \
    --role="$role" \
    --quiet >/dev/null
done

for role in \
  roles/viewer \
  roles/iam.workloadIdentityPoolViewer \
  roles/secretmanager.viewer; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${PLANNER_SA}" \
    --role="$role" \
    --quiet >/dev/null
done

gcloud storage buckets add-iam-policy-binding "gs://${STATE_BUCKET}" \
  --member="serviceAccount:${DEPLOYER_SA}" \
  --role="roles/storage.objectAdmin" \
  --quiet >/dev/null

gcloud storage buckets add-iam-policy-binding "gs://${STATE_BUCKET}" \
  --member="serviceAccount:${PLANNER_SA}" \
  --role="roles/storage.objectViewer" \
  --quiet >/dev/null

# 11. Set GitHub Actions repository variables
WIF_PROVIDER="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/providers/github"
gh variable set GCP_PROJECT_ID --repo "$REPO" --body "$PROJECT_ID"
gh variable set GCP_REGION --repo "$REPO" --body "$REGION"
gh variable set GCP_TFSTATE_BUCKET --repo "$REPO" --body "$STATE_BUCKET"
gh variable set GCP_WIF_PROVIDER --repo "$REPO" --body "$WIF_PROVIDER"
gh variable set GCP_DEPLOY_SERVICE_ACCOUNT --repo "$REPO" --body "$DEPLOYER_SA"
gh variable set GCP_PLAN_SERVICE_ACCOUNT --repo "$REPO" --body "$PLANNER_SA"
gh variable set GCP_BILLING_ACCOUNT --repo "$REPO" --body "$BILLING_ACCOUNT"

echo ""
echo "Bootstrap complete for ${PROJECT_ID}."
echo "Next: push to main (or re-run the Infra workflow) so CI adopts the bootstrapped resources and applies Terraform."
