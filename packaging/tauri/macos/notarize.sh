#!/usr/bin/env bash
set -euo pipefail

app_path=
dmg_path=
sign_identity="${APPLE_SIGNING_IDENTITY:-}"
keychain_profile="${APPLE_NOTARY_PROFILE:-}"
keychain_path="${TAURI_MACOS_KEYCHAIN_PATH:-}"
skip_dmg_sign=0
codesign_cmd="${TAURI_MACOS_CODESIGN:-codesign}"
ditto_cmd="${TAURI_MACOS_DITTO:-ditto}"
xcrun_cmd="${TAURI_MACOS_XCRUN:-xcrun}"
node_cmd="${TAURI_MACOS_NODE:-node}"

usage() {
  echo "usage: $0 [--app PATH] [--dmg PATH] [--sign-identity IDENTITY] [--keychain-profile PROFILE] [--keychain PATH] [--skip-dmg-sign]" >&2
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
    --sign-identity)
      sign_identity="${2:-}"
      shift 2
      ;;
    --keychain-profile)
      keychain_profile="${2:-}"
      shift 2
      ;;
    --keychain)
      keychain_path="${2:-}"
      shift 2
      ;;
    --skip-dmg-sign)
      skip_dmg_sign=1
      shift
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

auth_args=()
if [[ -n "${keychain_profile}" ]]; then
  auth_args=(--keychain-profile "${keychain_profile}")
elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_PASSWORD:-}" ]]; then
  auth_args=(
    --apple-id "${APPLE_ID}"
    --team-id "${APPLE_TEAM_ID}"
    --password "${APPLE_PASSWORD}"
  )
else
  echo 'notarization credentials missing: set --keychain-profile / APPLE_NOTARY_PROFILE or APPLE_ID + APPLE_TEAM_ID + APPLE_PASSWORD' >&2
  exit 1
fi

staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/tauri-macos-notarize.XXXXXXXX")"
cleanup() {
  rm -rf -- "${staging_dir}"
}
trap cleanup EXIT

parse_notary_field() {
  local json="$1"
  local field="$2"
  printf '%s' "${json}" | "${node_cmd}" -e '
    const fs = require("node:fs");
    const field = process.argv[1];
    const raw = fs.readFileSync(0, "utf8").trim();
    if (!raw) process.exit(0);
    try {
      const parsed = JSON.parse(raw);
      const value = parsed && typeof parsed[field] === "string" ? parsed[field] : "";
      process.stdout.write(value);
    } catch {
      process.exit(0);
    }
  ' "${field}"
}

submit_and_staple() {
  local submit_path="$1"
  local staple_path="$2"
  local label="$3"

  echo "Submitting ${label} for notarization: ${submit_path}"

  local submit_output submit_rc
  set +e
  submit_output="$("${xcrun_cmd}" notarytool submit "${submit_path}" "${auth_args[@]}" --wait --output-format json 2>&1)"
  submit_rc=$?
  set -e

  local submission_id submission_status
  submission_id="$(parse_notary_field "${submit_output}" id)"
  submission_status="$(parse_notary_field "${submit_output}" status)"

  if [[ -n "${submission_id}" ]]; then
    echo "Notarization ${label} submission ${submission_id}: status=${submission_status:-unknown}"
  fi

  if (( submit_rc != 0 )) || [[ "${submission_status}" != 'Accepted' ]]; then
    echo "Notarization failed for ${label} (exit=${submit_rc}, status=${submission_status:-unknown})" >&2
    if [[ -n "${submit_output}" ]]; then
      printf '%s\n' "${submit_output}" >&2
    fi
    if [[ -n "${submission_id}" ]]; then
      echo "Fetching notarization log for submission ${submission_id}..." >&2
      "${xcrun_cmd}" notarytool log "${submission_id}" "${auth_args[@]}" >&2 || true
    fi
    exit 1
  fi

  echo "Stapling notarization ticket to ${label}: ${staple_path}"
  "${xcrun_cmd}" stapler staple -v "${staple_path}"
}

if [[ -n "${app_path}" ]]; then
  if [[ ! -d "${app_path}" ]]; then
    echo "app bundle does not exist: ${app_path}" >&2
    exit 1
  fi

  app_name="$(basename -- "${app_path}")"
  zip_path="${staging_dir}/${app_name}.zip"
  "${ditto_cmd}" -c -k --keepParent "${app_path}" "${zip_path}"
  submit_and_staple "${zip_path}" "${app_path}" 'app bundle'
fi

if [[ -n "${dmg_path}" ]]; then
  if [[ ! -f "${dmg_path}" ]]; then
    echo "DMG does not exist: ${dmg_path}" >&2
    exit 1
  fi

  if (( skip_dmg_sign == 0 )); then
    if [[ -z "${sign_identity}" ]]; then
      echo 'signing identity required to sign DMG before notarization (set --sign-identity / APPLE_SIGNING_IDENTITY or pass --skip-dmg-sign)' >&2
      exit 1
    fi

    codesign_args=(--force --timestamp --sign "${sign_identity}")
    if [[ -n "${keychain_path}" ]]; then
      codesign_args+=(--keychain "${keychain_path}")
    fi
    echo "Signing DMG with secure timestamp: ${dmg_path}"
    "${codesign_cmd}" "${codesign_args[@]}" "${dmg_path}"
  fi

  submit_and_staple "${dmg_path}" "${dmg_path}" 'DMG'
fi
