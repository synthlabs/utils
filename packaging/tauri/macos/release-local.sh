#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
packaging_dir="$(cd -- "${script_dir}/.." && pwd)"

# shellcheck source=/dev/null
source "${packaging_dir}/platform.sh"

project_root=
universal="${TAURI_MACOS_UNIVERSAL:-0}"
signing_identity="${APPLE_SIGNING_IDENTITY:-}"
keychain_profile="${APPLE_NOTARY_PROFILE:-}"
toke_cmd="${TAURI_PACKAGING_TOKE:-toke}"
pnpm_cmd="${TAURI_PACKAGING_PNPM:-pnpm}"
security_cmd="${TAURI_MACOS_SECURITY:-security}"
hdiutil_cmd="${TAURI_MACOS_HDIUTIL:-hdiutil}"
cargo_cmd="${TAURI_MACOS_CARGO:-cargo}"
node_cmd="${TAURI_MACOS_NODE:-node}"

usage() {
  echo "usage: $0 --project-root PATH [--universal] [--identity IDENTITY] [--keychain-profile PROFILE] [--toke COMMAND] [--pnpm COMMAND]" >&2
}

while (( $# > 0 )); do
  case "$1" in
    --project-root)
      project_root="${2:-}"
      shift 2
      ;;
    --universal)
      universal=1
      shift
      ;;
    --identity)
      signing_identity="${2:-}"
      shift 2
      ;;
    --keychain-profile)
      keychain_profile="${2:-}"
      shift 2
      ;;
    --toke)
      toke_cmd="${2:-}"
      shift 2
      ;;
    --pnpm)
      pnpm_cmd="${2:-}"
      shift 2
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

if [[ -z "${project_root}" ]]; then
  usage
  exit 2
fi

platform="$(tauri_packaging_detect_platform)"
if [[ "${platform}" != 'macos' ]]; then
  echo "release-local.sh must run on macOS; detected ${platform}" >&2
  exit 2
fi

if [[ -z "${keychain_profile}" ]]; then
  echo 'missing notarytool keychain profile: pass --keychain-profile or set APPLE_NOTARY_PROFILE' >&2
  exit 1
fi

project_root="$(cd -- "${project_root}" && pwd)"

resolve_signing_identity() {
  if [[ -n "${signing_identity}" ]]; then
    printf '%s' "${signing_identity}"
    return 0
  fi

  local identities matches=()
  identities="$("${security_cmd}" find-identity -v -p codesigning)"
  while IFS= read -r match; do
    if [[ -n "${match}" ]]; then
      matches+=("${match}")
    fi
  done < <(sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' <<<"${identities}")

  if (( ${#matches[@]} == 1 )); then
    printf '%s' "${matches[0]}"
    return 0
  fi

  echo "expected exactly one valid Developer ID Application identity (found ${#matches[@]}); set APPLE_SIGNING_IDENTITY or pass --identity" >&2
  printf '%s\n' "${identities}" >&2
  exit 1
}

resolve_target_dir() {
  local cargo_metadata
  cargo_metadata="$("${cargo_cmd}" metadata --manifest-path "${project_root}/src-tauri/Cargo.toml" --format-version 1 --no-deps)"
  printf '%s' "${cargo_metadata}" | "${node_cmd}" -e '
    const fs = require("node:fs");
    const data = JSON.parse(fs.readFileSync(0, "utf8"));
    if (typeof data.target_directory !== "string" || data.target_directory.length === 0) {
      process.exit(1);
    }
    process.stdout.write(data.target_directory);
  '
}

read_tauri_field() {
  local field="$1"
  "${node_cmd}" -e '
    const fs = require("node:fs");
    const [configPath, field] = process.argv.slice(1);
    const config = JSON.parse(fs.readFileSync(configPath, "utf8"));
    const value = config[field];
    if (typeof value !== "string" || value.length === 0) {
      console.error("missing " + field + " in " + configPath);
      process.exit(1);
    }
    process.stdout.write(value);
  ' "${project_root}/src-tauri/tauri.conf.json" "${field}"
}

signing_identity="$(resolve_signing_identity)"
product_name="$(read_tauri_field productName)"
app_version="$(read_tauri_field version)"
target_dir="$(resolve_target_dir)"

tauri_args=(tauri build --bundles app)
if [[ "${universal}" == '1' || "${universal}" == 'true' ]]; then
  tauri_args+=(--target universal-apple-darwin)
  bundle_dir="${target_dir}/universal-apple-darwin/release/bundle"
  arch_suffix='universal'
else
  bundle_dir="${target_dir}/release/bundle"
  machine="$(tauri_packaging_machine)"
  case "${machine}" in
    arm64 | aarch64)
      arch_suffix='aarch64'
      ;;
    x86_64)
      arch_suffix='x64'
      ;;
    *)
      arch_suffix="${machine}"
      ;;
  esac
fi

cd -- "${project_root}"

# Sign .app via Tauri using local keychain identity, but keep notarization on notarytool's keychain profile.
(
  unset APPLE_ID APPLE_PASSWORD APPLE_TEAM_ID APPLE_API_KEY APPLE_API_ISSUER APPLE_API_KEY_PATH
  export APPLE_SIGNING_IDENTITY="${signing_identity}"
  if [[ -n "${toke_cmd}" ]]; then
    "${toke_cmd}" -v "${pnpm_cmd}" "${tauri_args[@]}"
  else
    "${pnpm_cmd}" "${tauri_args[@]}"
  fi
)

app_path="${bundle_dir}/macos/${product_name}.app"
if [[ ! -d "${app_path}" ]]; then
  echo "expected signed app bundle was not produced: ${app_path}" >&2
  exit 1
fi

"${script_dir}/notarize.sh" \
  --app "${app_path}" \
  --keychain-profile "${keychain_profile}"

staging_dir="$(mktemp -d "${TMPDIR:-/tmp}/tauri-macos-dmg.XXXXXXXX")"
cleanup() {
  rm -rf -- "${staging_dir}"
}
trap cleanup EXIT

cp -a "${app_path}" "${staging_dir}/${product_name}.app"
ln -s /Applications "${staging_dir}/Applications"

dmg_dir="${bundle_dir}/dmg"
mkdir -p -- "${dmg_dir}"
dmg_path="${dmg_dir}/${product_name}_${app_version}_${arch_suffix}.dmg"

"${hdiutil_cmd}" create \
  -volname "${product_name}" \
  -srcfolder "${staging_dir}" \
  -ov \
  -format UDZO \
  "${dmg_path}"

"${script_dir}/notarize.sh" \
  --dmg "${dmg_path}" \
  --sign-identity "${signing_identity}" \
  --keychain-profile "${keychain_profile}"

"${script_dir}/verify.sh" \
  --app "${app_path}" \
  --dmg "${dmg_path}" \
  --expected-identity "${signing_identity}"

echo "Signed, notarized, and stapled macOS artifacts ready:"
echo "  App: ${app_path}"
echo "  DMG: ${dmg_path}"
