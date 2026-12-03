#!/usr/bin/env bash
set -euo pipefail

keychain_path="${TAURI_MACOS_KEYCHAIN_PATH:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/tauri-signing-$$.keychain-db}"
security_cmd="${TAURI_MACOS_SECURITY:-security}"
openssl_cmd="${TAURI_MACOS_OPENSSL:-openssl}"
base64_cmd="${TAURI_MACOS_BASE64:-base64}"
github_env="${GITHUB_ENV:-}"

usage() {
  echo "usage: $0 [--keychain-path PATH] [--github-env PATH] [--security COMMAND] [--openssl COMMAND] [--base64 COMMAND]" >&2
}

while (( $# > 0 )); do
  case "$1" in
    --keychain-path)
      keychain_path="${2:-}"
      shift 2
      ;;
    --github-env)
      github_env="${2:-}"
      shift 2
      ;;
    --security)
      security_cmd="${2:-}"
      shift 2
      ;;
    --openssl)
      openssl_cmd="${2:-}"
      shift 2
      ;;
    --base64)
      base64_cmd="${2:-}"
      shift 2
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

for required_var in APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD APPLE_SIGNING_IDENTITY; do
  if [[ -z "${!required_var:-}" ]]; then
    echo "required environment variable is not set: ${required_var}" >&2
    exit 1
  fi
done

if [[ -z "${keychain_path}" ]]; then
  echo 'keychain path must not be empty' >&2
  exit 2
fi

temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/tauri-macos-cert.XXXXXXXX")"
p12_path="${temp_dir}/signing-cert.p12"

cleanup() {
  rm -rf -- "${temp_dir}"
}
trap cleanup EXIT

chmod 700 "${temp_dir}"
(
  umask 077
  printf '%s' "${APPLE_CERTIFICATE}" | "${base64_cmd}" -d >"${p12_path}"
)
chmod 600 "${p12_path}"

keychain_password="$("${openssl_cmd}" rand -hex 32)"
mkdir -p -- "$(dirname -- "${keychain_path}")"

if [[ -e "${keychain_path}" ]]; then
  "${security_cmd}" delete-keychain "${keychain_path}" >/dev/null 2>&1 || rm -f -- "${keychain_path}"
fi

"${security_cmd}" create-keychain -p "${keychain_password}" "${keychain_path}"
"${security_cmd}" set-keychain-settings -lut 21600 "${keychain_path}"
"${security_cmd}" unlock-keychain -p "${keychain_password}" "${keychain_path}"

# Explicit -f pkcs12 avoids implicit format detection failures on macOS 26+.
"${security_cmd}" import "${p12_path}" \
  -k "${keychain_path}" \
  -f pkcs12 \
  -t agg \
  -P "${APPLE_CERTIFICATE_PASSWORD}" \
  -T /usr/bin/codesign \
  -T /usr/bin/security \
  -T /usr/bin/productbuild \
  -T /usr/bin/pkgbuild >/dev/null

"${security_cmd}" set-key-partition-list \
  -S apple-tool:,apple:,codesign: \
  -s \
  -k "${keychain_password}" \
  "${keychain_path}" >/dev/null

existing_keychains=()
while IFS= read -r line; do
  cleaned="${line#"${line%%[![:space:]]*}"}"
  cleaned="${cleaned%\"}"
  cleaned="${cleaned#\"}"
  if [[ -n "${cleaned}" && "${cleaned}" != "${keychain_path}" ]]; then
    existing_keychains+=("${cleaned}")
  fi
done < <("${security_cmd}" list-keychains -d user)

if (( ${#existing_keychains[@]} > 0 )); then
  "${security_cmd}" list-keychains -d user -s "${keychain_path}" "${existing_keychains[@]}"
else
  "${security_cmd}" list-keychains -d user -s "${keychain_path}"
fi

identities="$("${security_cmd}" find-identity -v -p codesigning "${keychain_path}")"
if ! grep -Fq -- "${APPLE_SIGNING_IDENTITY}" <<<"${identities}"; then
  echo "expected signing identity not found in temporary keychain: ${APPLE_SIGNING_IDENTITY}" >&2
  printf '%s\n' "${identities}" >&2
  exit 1
fi

if [[ -n "${github_env}" ]]; then
  printf 'TAURI_MACOS_KEYCHAIN_PATH=%s\n' "${keychain_path}" >>"${github_env}"
fi

echo "Configured temporary signing keychain: ${keychain_path}"
