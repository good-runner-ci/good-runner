#!/usr/bin/env bash
set -euo pipefail
umask 077
export CLOUDSDK_CORE_DISABLE_FILE_LOGGING=1
# `gcloud kms keys versions import` wraps the key with the cryptography library.
export CLOUDSDK_PYTHON_SITEPACKAGES=1

repo=good-runner-ci/good-runner
project=good-runner-prod
region=us-central1
base_url=https://coordinator-103146527801.us-central1.run.app
while (($#)); do
  case "$1" in
    --base-url) base_url=${2:?missing --base-url value}; shift 2 ;;
    *) echo "Usage: $0 [--base-url URL]" >&2; exit 2 ;;
  esac
done
if [[ ! "$base_url" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]+)?$ ]]; then
  echo 'The base URL must be an HTTPS origin.' >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/good-runner-register.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
helper="$tmp/register-app"
"${IYI:-iyi}" build "$root/cmd/register_app/main.iyi" -o "$helper" --no-color >&2

variables="$(gh variable list --repo "$repo" --json name,value)"
variable() { printf '%s' "$variables" | jq -r --arg n "$1" '.[] | select(.name == $n) | .value'; }
secret_version() {
  gcloud secrets versions list "$1" --project="$project" --filter='state:ENABLED' --format='value(name)' | head -n 1
}
key_versions="$(gcloud kms keys versions list --project="$project" --location="$region" --keyring=good-runner --key=github-app-rsa --format='value(name)')"
key_version="$key_versions"
if [[ -n "$key_versions" && ( "$key_versions" == *$'\n'* || ( "$key_versions" != 1 && "$key_versions" != */cryptoKeyVersions/1 ) ) ]]; then
  echo 'The GitHub App KMS key has an unexpected version history. Resolve it before registration.' >&2
  exit 1
fi
webhook_version="$(secret_version good-runner-github-app-webhook-secret)"
client_version="$(secret_version good-runner-github-app-client-secret)"
app_id="$(variable GH_APP_ID)"
client_id="$(variable GH_APP_CLIENT_ID)"

if [[ -n "$app_id$client_id$webhook_version$client_version$key_version" ]]; then
  if [[ -z "$app_id" || -z "$client_id" || -z "$webhook_version" || -z "$client_version" || -z "$key_version" ]]; then
    echo 'Partial GitHub App credentials detected. Restore the missing credentials, or delete the existing App and its credential versions before starting again. Do not create a second App.' >&2
    exit 1
  fi
  existing_app="$(gh api /apps/goodrunner-app)"
  existing_id="$(printf '%s' "$existing_app" | jq -r '.id')"
  existing_owner="$(printf '%s' "$existing_app" | jq -r '.owner.login')"
  if [[ "$existing_id" != "$app_id" || "$existing_owner" != good-runner-ci ]]; then
    echo 'The existing GitHub App does not match GH_APP_ID and owner good-runner-ci. Restore the matching App and credentials before continuing.' >&2
    exit 1
  fi
  state="$(gcloud kms keys versions describe 1 --project="$project" --location="$region" --keyring=good-runner --key=github-app-rsa --format='value(state)')"
  if [[ "$state" != ENABLED ]]; then
    echo 'The GitHub App signing key version is not enabled.' >&2
    exit 1
  fi
else
  if gh api /apps/goodrunner-app >"$tmp/app.json" 2>"$tmp/gh-error"; then
    echo 'goodrunner-app already exists but its credentials are missing. Restore the credentials or delete the existing App before starting again.' >&2
    exit 1
  elif ! grep -q 'HTTP 404' "$tmp/gh-error"; then
    echo 'Could not determine whether goodrunner-app exists. Check GitHub authentication and retry.' >&2
    exit 1
  fi
  # Everything that can fail is set up before GitHub hands out the private key,
  # which it never returns a second time.
  for secret in db-password session-secret; do
    secret_version "good-runner-$secret" >/dev/null
  done
  gcloud sql users list --project="$project" --instance=good-runner-pg --format=json >/dev/null
  job="registration-$(date +%s)"
  gcloud kms import-jobs create "$job" --project="$project" --location="$region" --keyring=good-runner --import-method=rsa-oaep-3072-sha256-aes-256 --protection-level=software --quiet >/dev/null
  ready=false
  for _ in {1..120}; do
    state="$(gcloud kms import-jobs describe "$job" --project="$project" --location="$region" --keyring=good-runner --format='value(state)')"
    if [[ "$state" == ACTIVE ]]; then ready=true; break; fi
    if [[ "$state" != PENDING_GENERATION ]]; then echo "KMS import job failed: $state" >&2; exit 1; fi
    sleep 2
  done
  if [[ "$ready" != true ]]; then echo 'KMS import job did not become active.' >&2; exit 1; fi

  if ! app_json="$("$helper" --base-url "$base_url")"; then
    echo 'App registration or conversion failed. The App may exist; check GitHub and restore credentials or delete it before retrying.' >&2
    exit 1
  fi
  if ! printf '%s' "$app_json" | jq -e '.slug == "goodrunner-app" and .owner.login == "good-runner-ci" and (.id | type == "number" and . > 0) and ([.client_id, .client_secret, .webhook_secret, .pem] | all(type == "string" and length > 0))' >/dev/null; then
    echo 'GitHub returned the wrong App or incomplete credentials. Delete the App or restore its credentials before retrying.' >&2
    exit 1
  fi
  app_id="$(printf '%s' "$app_json" | jq -r '.id')"
  client_id="$(printf '%s' "$app_json" | jq -r '.client_id')"
  printf '%s' "$app_json" | jq -jr '.webhook_secret' | gcloud secrets versions add good-runner-github-app-webhook-secret --project="$project" --data-file=- >/dev/null
  printf '%s' "$app_json" | jq -jr '.client_secret' | gcloud secrets versions add good-runner-github-app-client-secret --project="$project" --data-file=- >/dev/null
  printf '%s' "$app_json" | jq -r '.pem' >"$tmp/key.pem"
  openssl pkcs8 -topk8 -nocrypt -in "$tmp/key.pem" -outform DER -out "$tmp/key.der"
  rm -f "$tmp/key.pem"
  unset app_json
  gcloud kms keys versions import --project="$project" --location="$region" --keyring=good-runner --key=github-app-rsa --import-job="$job" --algorithm=rsa-sign-pkcs1-2048-sha256 --target-key-file="$tmp/key.der" --quiet >/dev/null
  rm -f "$tmp/key.der"
  ready=false
  for _ in {1..120}; do
    state="$(gcloud kms keys versions describe 1 --project="$project" --location="$region" --keyring=good-runner --key=github-app-rsa --format='value(state)')"
    if [[ "$state" == ENABLED ]]; then ready=true; break; fi
    if [[ "$state" != PENDING_IMPORT ]]; then echo "KMS key import failed: $state" >&2; exit 1; fi
    sleep 2
  done
  if [[ "$ready" != true ]]; then echo 'KMS key version did not become enabled.' >&2; exit 1; fi
  # GitHub refuses variable names that start with GITHUB_.
  gh variable set GH_APP_ID --repo "$repo" --body "$app_id"
  gh variable set GH_APP_CLIENT_ID --repo "$repo" --body "$client_id"
fi

for secret in db-password session-secret; do
  if [[ -z "$(secret_version "good-runner-$secret")" ]]; then
    "$helper" --random | tr -d '\n' | gcloud secrets versions add "good-runner-$secret" --project="$project" --data-file=- >/dev/null
  fi
done
# The flags file is read from stdin so the password never appears in argv or Terraform state.
users="$(gcloud sql users list --project="$project" --instance=good-runner-pg --format=json)"
sql_user="$(printf '%s' "$users" | jq -er '[.[] | select(.name == "coordinator")] | if length == 0 then "absent" elif length == 1 and (.[0].type == null or .[0].type == "BUILT_IN") then "present" else "unexpected" end')"
case "$sql_user" in
  absent) sql_action=create ;;
  present) sql_action=set-password ;;
  *) echo 'The coordinator SQL user has an unexpected type or duplicate records.' >&2; exit 1 ;;
esac
gcloud secrets versions access latest --secret=good-runner-db-password --project="$project" | jq -Rs '{"--password":.}' | gcloud sql users "$sql_action" coordinator --project="$project" --instance=good-runner-pg --flags-file=/dev/stdin --quiet >/dev/null
gh variable set PUBLIC_BASE_URL --repo "$repo" --body "$base_url"
arm64="$(variable LINUX_ARM64_IMAGE)"
x64="$(variable LINUX_X64_IMAGE)"
if [[ -n "$arm64" && -n "$x64" ]]; then
  gh variable set ENABLE_COORDINATOR --repo "$repo" --body true
  echo 'Coordinator gate enabled. A qualifying push to main is required to run the infrastructure deployment.'
else
  echo 'Coordinator gate was not enabled by this command. Set the missing repository variables, then rerun:'
  [[ -n "$arm64" ]] || echo '  LINUX_ARM64_IMAGE'
  [[ -n "$x64" ]] || echo '  LINUX_X64_IMAGE'
fi
