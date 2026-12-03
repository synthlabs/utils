#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

for script in \
  "${script_dir}/build.sh" \
  "${script_dir}/install.sh" \
  "${script_dir}/platform.sh" \
  "${script_dir}/arch/build.sh" \
  "${script_dir}/arch/container-build.sh" \
  "${script_dir}/arch/container-entrypoint.sh" \
  "${script_dir}/arch/metadata.test.sh" \
  "${script_dir}/arch/verify.sh" \
  "${script_dir}/arch/verify-installed.sh" \
  "${script_dir}/aur/container-entrypoint.sh" \
  "${script_dir}/aur/container-publish.sh" \
  "${script_dir}/aur/container-ssh.test.sh" \
  "${script_dir}/aur/prepare-home.sh" \
  "${script_dir}/aur/ssh-home.test.sh" \
  "${script_dir}/aur/publish.sh" \
  "${script_dir}/aur/render.sh" \
  "${script_dir}/aur/render.test.sh" \
  "${script_dir}/aur/version-is-newer.sh" \
  "${script_dir}/aur/version-is-newer.test.sh" \
  "${script_dir}/macos/cleanup-keychain.sh" \
  "${script_dir}/macos/macos.test.sh" \
  "${script_dir}/macos/notarize.sh" \
  "${script_dir}/macos/release-local.sh" \
  "${script_dir}/macos/setup-keychain.sh" \
  "${script_dir}/macos/tauri-build.sh" \
  "${script_dir}/macos/verify.sh"
do
  bash -n "${script}"
done

"${script_dir}/install.test.sh"
"${script_dir}/macos/macos.test.sh"

if command -v makepkg >/dev/null 2>&1; then
  "${script_dir}/aur/render.test.sh"
fi
if command -v vercmp >/dev/null 2>&1; then
  "${script_dir}/aur/version-is-newer.test.sh"
fi

if grep -R -E -n 'PEPO_|Pepo|pepo' "${script_dir}" \
  --exclude='README.md' \
  --exclude='test.sh'; then
  echo 'shared packaging contains a Pepo-specific identifier' >&2
  exit 1
fi

echo 'shared Tauri packaging tests passed'
