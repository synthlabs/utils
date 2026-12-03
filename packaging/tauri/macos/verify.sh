#!/usr/bin/env bash
set -euo pipefail

app_path=
dmg_path=
expected_identity="${APPLE_SIGNING_IDENTITY:-}"
codesign_cmd="${TAURI_MACOS_CODESIGN:-codesign}"
xcrun_cmd="${TAURI_MACOS_XCRUN:-xcrun}"
spctl_cmd="${TAURI_MACOS_SPCTL:-spctl}"

usage() {
  echo "usage: $0 [--app PATH] [--dmg PATH] [--expected-identity IDENTITY]" >&2
}

while (( $# > 0 )); do
  case "$1" in
    --app)
      app_path="${2:-}"
      shift 2
      ;;
    --dmg)
      dmg_path="${2:-}"
      shift 2
      ;;
    --expected-identity)
      expected_identity="${2:-}"
      shift 2
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

if [[ -z "${app_path}" && -z "${dmg_path}" ]]; then
  usage
  exit 2
fi

fail() {
  echo "macOS artifact verification failed: $*" >&2
  exit 1
}

assert_contains_fixed() {
  local text="$1"
  local expected="$2"
  local description="$3"
  grep -Fq -- "${expected}" <<<"${text}" || fail "${description} (missing: ${expected})"
}

assert_not_contains_fixed() {
  local text="$1"
  local unexpected="$2"
  local description="$3"
  if grep -Fq -- "${unexpected}" <<<"${text}"; then
    fail "${description} (unexpected: ${unexpected})"
  fi
}

assert_matches_regex() {
  local text="$1"
  local pattern="$2"
  local description="$3"
  grep -Eq -- "${pattern}" <<<"${text}" || fail "${description} (pattern: ${pattern})"
}

verify_common_signature_metadata() {
  local details="$1"
  local label="$2"

  assert_contains_fixed "${details}" 'Authority=Developer ID Application:' "${label} is not signed with a Developer ID Application certificate"
  if [[ -n "${expected_identity}" ]]; then
    assert_contains_fixed "${details}" "Authority=${expected_identity}" "${label} authority does not match expected signing identity"
  fi
  assert_contains_fixed "${details}" 'Timestamp=' "${label} signature is missing a secure timestamp"
  assert_not_contains_fixed "${details}" 'TeamIdentifier=not set' "${label} has no TeamIdentifier"
  assert_not_contains_fixed "${details}" 'Signature=adhoc' "${label} is ad-hoc signed"
}

if [[ -n "${app_path}" ]]; then
  [[ -d "${app_path}" ]] || fail "app bundle does not exist: ${app_path}"

  echo "Verifying app bundle signature, Hardened Runtime, stapled ticket, and Gatekeeper assessment: ${app_path}"
  "${codesign_cmd}" --verify --deep --strict --verbose=2 "${app_path}"

  app_details="$("${codesign_cmd}" -dv --verbose=4 "${app_path}" 2>&1)"
  verify_common_signature_metadata "${app_details}" 'app bundle'
  assert_matches_regex "${app_details}" '^CodeDirectory .*flags=.*runtime' 'app bundle does not have Hardened Runtime enabled'

  app_entitlements="$("${codesign_cmd}" -d --entitlements - --xml "${app_path}" 2>&1)"
  assert_not_contains_fixed "${app_entitlements}" 'com.apple.security.get-task-allow' 'app bundle contains debug get-task-allow entitlement'

  "${xcrun_cmd}" stapler validate -v "${app_path}"
  "${spctl_cmd}" -a -vv --type exec "${app_path}"
fi

if [[ -n "${dmg_path}" ]]; then
  [[ -f "${dmg_path}" ]] || fail "DMG does not exist: ${dmg_path}"

  echo "Verifying DMG signature, stapled ticket, and Gatekeeper assessment: ${dmg_path}"
  "${codesign_cmd}" --verify --verbose=2 "${dmg_path}"

  dmg_details="$("${codesign_cmd}" -dv --verbose=4 "${dmg_path}" 2>&1)"
  verify_common_signature_metadata "${dmg_details}" 'DMG'

  "${xcrun_cmd}" stapler validate -v "${dmg_path}"
  "${spctl_cmd}" -a -t open --context context:primary-signature -vv "${dmg_path}"
fi

echo 'macOS signing, notarization, and Gatekeeper verification passed'
