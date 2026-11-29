#!/usr/bin/env bash
set -euo pipefail

keychain_path="${TAURI_MACOS_KEYCHAIN_PATH:-}"
security_cmd="${TAURI_MACOS_SECURITY:-security}"

usage() {
  echo "usage: $0 [--keychain-path PATH] [--security COMMAND]" >&2
}

while (( $# > 0 )); do
  case "$1" in
    --keychain-path)
      keychain_path="${2:-}"
      shift 2
      ;;
    --security)
      security_cmd="${2:-}"
      shift 2
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

if [[ -z "${keychain_path}" ]]; then
  exit 0
fi

"${security_cmd}" delete-keychain "${keychain_path}" >/dev/null 2>&1 || true
rm -f -- "${keychain_path}"
echo "Cleaned up temporary signing keychain: ${keychain_path}"
