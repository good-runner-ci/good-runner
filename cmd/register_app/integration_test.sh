#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/good-runner-test.XXXXXX")"
server_pid=
register_pid=
cleanup() {
  [[ -z "$register_pid" ]] || kill "$register_pid" 2>/dev/null || true
  [[ -z "$server_pid" ]] || kill "$server_pid" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/work"
cat >"$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  'variable list')
    if [[ "${FAKE_PARTIAL:-}" == 1 ]]; then
      printf '%s\n' '[{"name":"GH_APP_ID","value":"123"}]'
    elif [[ "${FAKE_EXISTING:-}" == 1 ]]; then
      printf '%s\n' '[{"name":"GH_APP_ID","value":"123"},{"name":"GH_APP_CLIENT_ID","value":"client-id"},{"name":"LINUX_ARM64_IMAGE","value":"arm-image"},{"name":"LINUX_X64_IMAGE","value":"x64-image"}]'
    else
      printf '%s\n' '[{"name":"LINUX_ARM64_IMAGE","value":"arm-image"},{"name":"LINUX_X64_IMAGE","value":"x64-image"}]'
    fi ;;
  'variable set')
    if [[ "$3" == GITHUB_* ]]; then echo 'HTTP 422: Variable names must not start with GITHUB_.' >&2; exit 1; fi
    printf '%s\n' "$3" >>"$FAKE_ACTIONS" ;;
  'api /apps/goodrunner-app')
    if [[ "${FAKE_EXISTING:-}" == 1 ]]; then echo '{"id":123,"owner":{"login":"good-runner-ci"}}'; else echo 'HTTP 404' >&2; exit 1; fi ;;
  *) exit 1 ;;
esac
EOF
cat >"$tmp/bin/gcloud" <<'EOF'
#!/usr/bin/env bash
case "$1 $2 $3" in
  'secrets versions list') [[ "${FAKE_EXISTING:-}" != 1 ]] || echo 1 ;;
  'kms keys versions')
    if [[ "$4" == describe ]]; then
      echo ENABLED
    elif [[ "$4" == list && "${FAKE_EXISTING:-}" == 1 ]]; then
      echo 1
    elif [[ "$4" == import ]]; then
      for arg in "$@"; do
        case "$arg" in
          --target-key-file=*)
            file="${arg#*=}"
            [[ "$(cat "$file")" == fake-private-key-value ]]
            [[ "$(stat -c %a "$file" 2>/dev/null || stat -f %Lp "$file")" == 600 ]]
            exit 0 ;;
        esac
      done
      exit 1
    fi ;;
  'secrets versions add')
    value="$(cat)"
    case "$4" in
      good-runner-github-app-webhook-secret) [[ "$value" == fake-webhook-secret-value ]] ;;
      good-runner-github-app-client-secret) [[ "$value" == fake-client-secret-value ]] ;;
      good-runner-db-password|good-runner-session-secret) [[ "$value" =~ ^[a-f0-9]{64}$ ]] ;;
      *) exit 1 ;;
    esac ;;
  'secrets versions access') printf 'fake-db-password-value' ;;
  'kms import-jobs create') exit 0 ;;
  'kms import-jobs describe') echo ACTIVE ;;
  'sql users list')
    if [[ "${FAKE_EXISTING:-}" == 1 ]]; then
      printf '%s\n' '[{"name":"coordinator","type":"BUILT_IN"}]'
    else
      printf '%s\n' '[]'
    fi ;;
  'sql users create'|'sql users set-password')
    printf 'sql-%s\n' "$3" >>"$FAKE_ACTIONS"
    jq -e '."--password" == "fake-db-password-value"' >/dev/null ;;
  *) exit 1 ;;
esac
EOF
cat >"$tmp/bin/openssl" <<'EOF'
#!/usr/bin/env bash
while (($#)); do
  if [[ "$1" == -in ]]; then input="$2"; fi
  if [[ "$1" == -out ]]; then cp "$input" "$2"; exit 0; fi
  shift
done
exit 1
EOF
chmod +x "$tmp/bin/gh" "$tmp/bin/gcloud" "$tmp/bin/openssl"
export PATH="$tmp/bin:$PATH" FAKE_ACTIONS="$tmp/actions" TMPDIR="$tmp/work"
"${IYI:-iyi}" build "$root/cmd/register_app/fake_github.iyi" -o "$tmp/fake" --no-color
"$tmp/fake" >"$tmp/port" 2>"$tmp/fake.err" & server_pid=$!
for _ in {1..100}; do [[ -s "$tmp/port" ]] && break; sleep .1; done
port="$(cat "$tmp/port")"
export GOOD_RUNNER_GITHUB_API_URL="http://127.0.0.1:$port"
"$root/scripts/register-github-app.sh" >"$tmp/out" 2>"$tmp/err" & register_pid=$!
for _ in {1..600}; do grep -q 'Open http://' "$tmp/err" && break; sleep .1; done
url="$(sed -n 's/^Open \(http:[^ ]*\) in your browser\.$/\1/p' "$tmp/err")"
[[ -n "$url" ]]
[[ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: attacker.invalid' "$url")" == 400 ]]
page="$(curl -fsS "$url")"
manifest="$(printf '%s' "$page" | sed 's/.*name="manifest" value="\([^"]*\)".*/\1/; s/\&quot;/"/g; s/\&lt;/</g; s/\&gt;/>/g; s/\&amp;/\&/g')"
printf '%s' "$manifest" | jq -e '.name == "goodrunner-app" and .public == true and .default_permissions.administration == "write" and .default_permissions.actions == "read" and .default_permissions.metadata == "read" and (.default_events | sort) == ["repository","workflow_job"]' >/dev/null
callback="$(printf '%s' "$manifest" | jq -r .redirect_url)"
state="$(printf '%s' "$page" | sed 's/.*state=\([a-f0-9]*\).*/\1/')"
[[ "$(curl -s -o /dev/null -w '%{http_code}' "$callback?code=abc123&state=wrong")" == 400 ]]
curl -fsS "$callback?code=abc123&state=$state" >/dev/null
wait "$register_pid"
register_pid=
grep -qx GH_APP_ID "$tmp/actions"
grep -qx GH_APP_CLIENT_ID "$tmp/actions"
grep -qx ENABLE_COORDINATOR "$tmp/actions"
grep -qx sql-create "$tmp/actions"
if grep -Eq 'fake-(client-secret|webhook-secret|private-key|db-password)-value' "$tmp/out" "$tmp/err"; then
  echo 'Secret appeared in output' >&2; exit 1
fi
if find "$tmp/work" -type f | grep -q .; then
  echo 'Registration left temporary files behind' >&2; exit 1
fi
if FAKE_PARTIAL=1 "$root/scripts/register-github-app.sh" >"$tmp/partial.out" 2>"$tmp/partial.err"; then
  echo 'Partial App credentials were accepted' >&2; exit 1
fi
grep -q 'Partial GitHub App credentials detected' "$tmp/partial.err"
FAKE_EXISTING=1 "$root/scripts/register-github-app.sh" >"$tmp/retry.out" 2>"$tmp/retry.err"
grep -qx sql-set-password "$tmp/actions"
echo 'Registration integration test passed'
