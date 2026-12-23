#!/usr/bin/env bash
set +x
set -euo pipefail

REPO="${GITHUB_REPOSITORY:-good-runner-ci/good-runner}"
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
require_cmd jq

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
COORDINATOR_SA="good-runner-coordinator@${PROJECT_ID}.iam.gserviceaccount.com"
DEPLOYER_SA="good-runner-deployer@${PROJECT_ID}.iam.gserviceaccount.com"
PLANNER_SA="good-runner-planner@${PROJECT_ID}.iam.gserviceaccount.com"
BUDGET_NAME="${PROJECT_ID} monthly alert"

echo ""
echo "Bootstrap plan for ${REPO}:"
echo "  Project ID:       ${PROJECT_ID}"
echo "  Region:           ${REGION}"
echo "  Billing Account:  ${BILLING_ACCOUNT}"
echo "  Budget Alert:     \$100/month (50%, 80%, 100%) on billing account"
echo "  TF State Bucket:  gs://${STATE_BUCKET}"
echo "  WIF Pool/Prov:    github / github"
echo "  KMS & Secrets:    good-runner keyring (github-app-rsa, release-ed25519) + 4 secret containers"
echo "  Custom Roles:     goodRunnerTerraformDeployer (read-only KMS/Secret metadata),"
echo "                    goodRunnerTerraformProjectIam (conditional setIamPolicy)"
echo "  Service Accounts: ${COORDINATOR_SA}, ${DEPLOYER_SA}, ${PLANNER_SA}"
echo "  GitHub Repo Vars: GCP_PROJECT_ID, GCP_REGION, GCP_TFSTATE_BUCKET, GCP_WIF_PROVIDER,"
echo "                    GCP_DEPLOY_SERVICE_ACCOUNT, GCP_PLAN_SERVICE_ACCOUNT"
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
  cloudkms.googleapis.com \
  secretmanager.googleapis.com \
  --project="$PROJECT_ID" \
  --quiet

PROJECT_NUMBER="$(gcloud projects describe "$PROJECT_ID" --format="value(projectNumber)")"

# 5. Create $100/month budget alert on the billing account (idempotent)
budgets="$(gcloud billing budgets list --billing-account="$BILLING_ACCOUNT" --billing-project="$PROJECT_ID" --format="value(displayName)")"
if ! grep -Fxq "$BUDGET_NAME" <<<"$budgets"; then
  gcloud billing budgets create \
    --billing-account="$BILLING_ACCOUNT" \
    --billing-project="$PROJECT_ID" \
    --display-name="$BUDGET_NAME" \
    --budget-amount=100USD \
    --filter-projects="projects/${PROJECT_NUMBER}" \
    --threshold-rule=percent=0.5 \
    --threshold-rule=percent=0.8 \
    --threshold-rule=percent=1.0 \
    --quiet
fi

# 6. Create Terraform state bucket (idempotent)
if ! gcloud storage buckets describe "gs://${STATE_BUCKET}" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://${STATE_BUCKET}" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --uniform-bucket-level-access \
    --quiet
fi
gcloud storage buckets update "gs://${STATE_BUCKET}" --versioning --quiet

# 7. Create WIF pool and OIDC provider (idempotent)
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
else
  gcloud iam workload-identity-pools providers update-oidc "github" \
    --project="$PROJECT_ID" \
    --location="global" \
    --workload-identity-pool="github" \
    --attribute-mapping="$MAPPING" \
    --attribute-condition="$CONDITION" \
    --quiet
fi

# Release signing uses a separate pool so the ordinary push identity cannot
# impersonate the signer. Only the release workflow on a version tag enters it.
if ! gcloud iam workload-identity-pools describe "github-release" --project="$PROJECT_ID" --location="global" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools create "github-release" --project="$PROJECT_ID" --location="global" \
    --display-name="GitHub release signing" --quiet
fi
RELEASE_CONDITION="assertion.repository == '${REPO}' && assertion.event_name == 'push' && assertion.ref.matches('^refs/tags/v[0-9]+[.][0-9]+[.][0-9]+$') && assertion.workflow_ref == '${REPO}/.github/workflows/release.yml@' + assertion.ref"
if ! gcloud iam workload-identity-pools providers describe "github-release" \
  --project="$PROJECT_ID" --location="global" --workload-identity-pool="github-release" >/dev/null 2>&1; then
  gcloud iam workload-identity-pools providers create-oidc "github-release" \
    --project="$PROJECT_ID" --location="global" --workload-identity-pool="github-release" \
    --issuer-uri="https://token.actions.githubusercontent.com" \
    --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository" \
    --attribute-condition="$RELEASE_CONDITION" --quiet
else
  gcloud iam workload-identity-pools providers update-oidc "github-release" \
    --project="$PROJECT_ID" --location="global" --workload-identity-pool="github-release" \
    --attribute-mapping="google.subject=assertion.sub,attribute.repository=assertion.repository" \
    --attribute-condition="$RELEASE_CONDITION" --quiet
fi
RELEASE_SA="good-runner-release@${PROJECT_ID}.iam.gserviceaccount.com"
if ! gcloud iam service-accounts describe "$RELEASE_SA" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam service-accounts create "good-runner-release" --project="$PROJECT_ID" \
    --display-name="GitHub release signer" --quiet
fi
gcloud iam service-accounts add-iam-policy-binding "$RELEASE_SA" --project="$PROJECT_ID" \
  --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github-release/attribute.repository/${REPO}" \
  --quiet >/dev/null

# 8. Create coordinator, deployer, and planner service accounts (idempotent)
if ! gcloud iam service-accounts describe "$COORDINATOR_SA" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam service-accounts create "good-runner-coordinator" \
    --project="$PROJECT_ID" \
    --display-name="Cloud Run runtime identity for good-runner coordinator" \
    --quiet
fi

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

# 9. Bind WIF identities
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

# Remove the pre-transfer principals after adding their replacements.
OLD_REPO="jwaldrip/good-runner"
for binding in "$DEPLOYER_SA:push" "$PLANNER_SA:pull_request"; do
  account="${binding%:*}"
  event="${binding##*:}"
  member="principalSet://iam.googleapis.com/projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/attribute.repo_event/${OLD_REPO}:${event}"
  if gcloud iam service-accounts get-iam-policy "$account" --project="$PROJECT_ID" --format=json |
    jq -e --arg member "$member" '.bindings[]? | select(.role == "roles/iam.workloadIdentityUser" and ((.members // []) | index($member)))' >/dev/null; then
    gcloud iam service-accounts remove-iam-policy-binding "$account" \
      --project="$PROJECT_ID" --role="roles/iam.workloadIdentityUser" \
      --member="$member" --quiet >/dev/null
  fi
done

# 10. Create KMS key ring, keys, and coordinator bindings (deployer never gets KMS IAM/signing)
if ! gcloud kms keyrings describe "good-runner" --project="$PROJECT_ID" --location="$REGION" >/dev/null 2>&1; then
  gcloud kms keyrings create "good-runner" --project="$PROJECT_ID" --location="$REGION" --quiet
fi

if ! gcloud kms keys describe "github-app-rsa" --project="$PROJECT_ID" --location="$REGION" --keyring="good-runner" >/dev/null 2>&1; then
  gcloud kms keys create "github-app-rsa" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --keyring="good-runner" \
    --purpose="asymmetric-signing" \
    --default-algorithm="rsa-sign-pkcs1-2048-sha256" \
    --protection-level="software" \
    --skip-initial-version-creation \
    --import-only \
    --quiet
fi

if ! gcloud kms keys describe "release-ed25519" --project="$PROJECT_ID" --location="$REGION" --keyring="good-runner" >/dev/null 2>&1; then
  gcloud kms keys create "release-ed25519" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --keyring="good-runner" \
    --purpose="asymmetric-signing" \
    --default-algorithm="ec-sign-ed25519" \
    --protection-level="software" \
    --quiet
fi

gcloud kms keys add-iam-policy-binding "github-app-rsa" \
  --project="$PROJECT_ID" \
  --location="$REGION" \
  --keyring="good-runner" \
  --member="serviceAccount:${COORDINATOR_SA}" \
  --role="roles/cloudkms.signerVerifier" \
  --quiet >/dev/null

gcloud kms keys add-iam-policy-binding "release-ed25519" \
  --project="$PROJECT_ID" \
  --location="$REGION" \
  --keyring="good-runner" \
  --member="serviceAccount:${COORDINATOR_SA}" \
  --role="roles/cloudkms.publicKeyViewer" \
  --quiet >/dev/null

gcloud kms keys add-iam-policy-binding "release-ed25519" \
  --project="$PROJECT_ID" --location="$REGION" --keyring="good-runner" \
  --member="serviceAccount:${RELEASE_SA}" --role="roles/cloudkms.signerVerifier" \
  --quiet >/dev/null

# 11. Create Secret Manager containers and coordinator accessors (deployer never gets secret read/IAM)
for secret_suffix in github-app-client-secret github-app-webhook-secret session-secret db-password; do
  secret_id="good-runner-${secret_suffix}"
  if ! gcloud secrets describe "$secret_id" --project="$PROJECT_ID" >/dev/null 2>&1; then
    gcloud secrets create "$secret_id" --project="$PROJECT_ID" --replication-policy="automatic" --quiet
  fi
  gcloud secrets add-iam-policy-binding "$secret_id" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:${COORDINATOR_SA}" \
    --role="roles/secretmanager.secretAccessor" \
    --quiet >/dev/null
done

# 12. Create custom roles for Terraform deployer (no secret read, no KMS sign/IAM, constrained setIamPolicy)
DEPLOYER_ROLE_ID="goodRunnerTerraformDeployer"
DEPLOYER_PERMS="cloudkms.cryptoKeys.get,cloudkms.cryptoKeys.getIamPolicy,cloudkms.cryptoKeys.list,cloudkms.keyRings.get,cloudkms.keyRings.list,cloudkms.locations.get,cloudkms.locations.list,resourcemanager.projects.get,resourcemanager.projects.getIamPolicy,secretmanager.locations.get,secretmanager.locations.list,secretmanager.secrets.get,secretmanager.secrets.getIamPolicy,secretmanager.secrets.list"

if ! gcloud iam roles describe "$DEPLOYER_ROLE_ID" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam roles create "$DEPLOYER_ROLE_ID" \
    --project="$PROJECT_ID" \
    --title="Good Runner Terraform Deployer" \
    --description="Read-only KMS and Secret Manager metadata plus project read permissions for Terraform." \
    --permissions="$DEPLOYER_PERMS" \
    --quiet
else
  gcloud iam roles update "$DEPLOYER_ROLE_ID" \
    --project="$PROJECT_ID" \
    --permissions="$DEPLOYER_PERMS" \
    --quiet
fi

PROJECT_IAM_ROLE_ID="goodRunnerTerraformProjectIam"
PROJECT_IAM_PERMS="resourcemanager.projects.setIamPolicy"

if ! gcloud iam roles describe "$PROJECT_IAM_ROLE_ID" --project="$PROJECT_ID" >/dev/null 2>&1; then
  gcloud iam roles create "$PROJECT_IAM_ROLE_ID" \
    --project="$PROJECT_ID" \
    --title="Good Runner Terraform Project IAM" \
    --description="Project IAM policy write permission, constrained by IAM condition to Terraform-managed roles." \
    --permissions="$PROJECT_IAM_PERMS" \
    --quiet
else
  gcloud iam roles update "$PROJECT_IAM_ROLE_ID" \
    --project="$PROJECT_ID" \
    --permissions="$PROJECT_IAM_PERMS" \
    --quiet
fi

# 13. Grant deployer and planner roles
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${DEPLOYER_SA}" \
  --role="projects/${PROJECT_ID}/roles/${DEPLOYER_ROLE_ID}" \
  --condition=None \
  --quiet >/dev/null

ALLOWED_ROLES="'roles/cloudsql.client', 'roles/iam.workloadIdentityPoolViewer', 'roles/secretmanager.viewer', 'roles/viewer'"
condition_file="$(mktemp "${TMPDIR:-/tmp}/good-runner-iam-condition.XXXXXX")"
trap 'rm -f -- "$condition_file"' EXIT
jq -n --arg expression "api.getAttribute('iam.googleapis.com/modifiedGrantsByRole', []).hasOnly([${ALLOWED_ROLES}])" \
  '{title: "terraform-managed-roles-only", description: "Restrict setIamPolicy grants to the exact roles declared in Terraform.", expression: $expression}' > "$condition_file"
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
  --member="serviceAccount:${DEPLOYER_SA}" \
  --role="projects/${PROJECT_ID}/roles/${PROJECT_IAM_ROLE_ID}" \
  --condition-from-file="$condition_file" \
  --quiet >/dev/null

for role in \
  roles/artifactregistry.admin \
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
    --condition=None \
    --quiet >/dev/null
done

for role in \
  roles/viewer \
  roles/iam.workloadIdentityPoolViewer \
  roles/secretmanager.viewer; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${PLANNER_SA}" \
    --role="$role" \
    --condition=None \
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

# 14. Set GitHub Actions repository variables
WIF_PROVIDER="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/providers/github"
gh variable set GCP_PROJECT_ID --repo "$REPO" --body "$PROJECT_ID"
gh variable set GCP_REGION --repo "$REPO" --body "$REGION"
gh variable set GCP_TFSTATE_BUCKET --repo "$REPO" --body "$STATE_BUCKET"
gh variable set GCP_WIF_PROVIDER --repo "$REPO" --body "$WIF_PROVIDER"
gh variable set GCP_DEPLOY_SERVICE_ACCOUNT --repo "$REPO" --body "$DEPLOYER_SA"
gh variable set GCP_PLAN_SERVICE_ACCOUNT --repo "$REPO" --body "$PLANNER_SA"
gh variable set GCP_RELEASE_WIF_PROVIDER --repo "$REPO" --body "projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github-release/providers/github-release"
gh variable set GCP_RELEASE_SERVICE_ACCOUNT --repo "$REPO" --body "$RELEASE_SA"

echo ""
echo "Bootstrap complete for ${PROJECT_ID}."
echo "Next: push to main (or re-run the Infra workflow) so CI adopts the bootstrapped resources and applies Terraform."
