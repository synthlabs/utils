#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
pnpm_cmd="${TAURI_MACOS_PNPM:-pnpm}"
cargo_cmd="${TAURI_MACOS_CARGO:-cargo}"
node_cmd="${TAURI_MACOS_NODE:-node}"

subcommand="${1:-}"
target_triple=
profile=release

parse_args() {
  local args=("$@")
  local index=0
  while (( index < ${#args[@]} )); do
    case "${args[${index}]}" in
      --)
        break
        ;;
      --target | -t)
        if (( index + 1 < ${#args[@]} )); then
          target_triple="${args[$((index + 1))]}"
          index=$((index + 2))
          continue
        fi
        ;;
      --target=*)
        target_triple="${args[${index}]#--target=}"
        ;;
      --profile)
        if (( index + 1 < ${#args[@]} )); then
          profile="${args[$((index + 1))]}"
          index=$((index + 2))
          continue
        fi
        ;;
      --profile=*)
        profile="${args[${index}]#--profile=}"
        ;;
      --debug | -d)
        profile=debug
        ;;
    esac
    index=$((index + 1))
  done
}

resolve_target_dir() {
  local cargo_metadata
  cargo_metadata="$("${cargo_cmd}" metadata --manifest-path src-tauri/Cargo.toml --format-version 1 --no-deps)"
  printf '%s' "${cargo_metadata}" | "${node_cmd}" -e '
    const fs = require("node:fs");
    const data = JSON.parse(fs.readFileSync(0, "utf8"));
    if (typeof data.target_directory !== "string" || data.target_directory.length === 0) {
      process.exit(1);
    }
    process.stdout.write(data.target_directory);
  '
}

find_single_fresh_entry() {
  local directory="$1"
  local suffix="$2"
  local entry_kind="$3"
  local since_ms="$4"

  "${node_cmd}" -e '
    const fs = require("node:fs");
    const path = require("node:path");
    const [directory, suffix, entryKind, sinceMsRaw] = process.argv.slice(1);
    const sinceMs = Number(sinceMsRaw);
    if (!fs.existsSync(directory)) {
      console.error("bundle directory does not exist: " + directory);
      process.exit(1);
    }
    const candidates = fs
      .readdirSync(directory, { withFileTypes: true })
      .filter((entry) => entry.name.endsWith(suffix))
      .filter((entry) => (entryKind === "dir" ? entry.isDirectory() : entry.isFile()))
      .map((entry) => {
        const fullPath = path.join(directory, entry.name);
        return { fullPath, mtimeMs: fs.statSync(fullPath).mtimeMs };
      });
    // Allow 1s floor tolerance for filesystems with 1-second mtime resolution.
    const fresh = candidates.filter((item) => item.mtimeMs >= sinceMs - 1000);
    if (fresh.length !== 1) {
      console.error("expected exactly one fresh " + suffix + " artifact in " + directory + ", found " + fresh.length);
      for (const item of fresh) console.error("  " + item.fullPath);
      process.exit(1);
    }
    process.stdout.write(fresh[0].fullPath);
  ' "${directory}" "${suffix}" "${entry_kind}" "${since_ms}"
}

parse_args "$@"
start_ms="$("${node_cmd}" -e 'process.stdout.write(String(Date.now()))')"

# GitHub Actions expressions yield empty strings when secrets are gated off; unset them so Tauri sees None.
for apple_var in \
  APPLE_SIGNING_IDENTITY \
  APPLE_ID \
  APPLE_PASSWORD \
  APPLE_TEAM_ID \
  APPLE_CERTIFICATE \
  APPLE_CERTIFICATE_PASSWORD
do
  if [[ -z "${!apple_var:-}" ]]; then
    unset "${apple_var}"
  fi
done

"${pnpm_cmd}" tauri "$@"

if [[ "${subcommand}" != 'build' || "${TAURI_MACOS_NOTARIZE_DMG:-0}" != '1' ]]; then
  exit 0
fi

target_dir="$(resolve_target_dir)"
if [[ -n "${target_triple}" ]]; then
  bundle_dir="${target_dir}/${target_triple}/${profile}/bundle"
else
  bundle_dir="${target_dir}/${profile}/bundle"
fi

app_path="$(find_single_fresh_entry "${bundle_dir}/macos" '.app' dir "${start_ms}")"
dmg_path="$(find_single_fresh_entry "${bundle_dir}/dmg" '.dmg' file "${start_ms}")"

"${script_dir}/notarize.sh" --dmg "${dmg_path}"
"${script_dir}/verify.sh" --app "${app_path}" --dmg "${dmg_path}"
