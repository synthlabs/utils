#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
packaging_dir="$(cd -- "${script_dir}/.." && pwd)"
tmp_base="${TMPDIR:-/tmp}"
tmp_base="${tmp_base%/}"
test_root="$(mktemp -d "${tmp_base}/tauri-packaging-macos-test.XXXXXXXX")"
project_root="${test_root}/repo with spaces"
fake_bin="${test_root}/bin"

cleanup() {
  rm -rf -- "${test_root}"
}
trap cleanup EXIT

fail() {
  echo "test failure: $*" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local expected="$2"
  grep -Fq -- "${expected}" "${file}" || fail "${file} does not contain ${expected}"
}

assert_not_contains() {
  local file="$1"
  local unexpected="$2"
  if grep -Fq -- "${unexpected}" "${file}"; then
    fail "${file} unexpectedly contains ${unexpected}"
  fi
}

assert_fails() {
  local message="$1"
  shift
  if "$@"; then
    fail "${message}"
  fi
}

mkdir -p "${project_root}/src-tauri" "${fake_bin}"
touch "${project_root}/src-tauri/Cargo.toml"
cat >"${project_root}/src-tauri/tauri.conf.json" <<'EOF'
{
  "productName": "SampleApp",
  "version": "1.2.3",
  "identifier": "com.example.sample"
}
EOF

# Mock tools
cat >"${fake_bin}/security" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '<%s>\n' "$@" >>"${MACOS_TEST_SECURITY_LOG}"
case "${1:-}" in
  create-keychain)
    touch -- "${@: -1}"
    ;;
  list-keychains)
    if [[ "$*" != *' -s '* ]]; then
      printf '    "/Users/test/Library/Keychains/login.keychain-db"\n'
    fi
    ;;
  find-identity)
    case "${MACOS_TEST_IDENTITY_MODE:-one}" in
      one)
        printf '  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Developer ID Application: Example Dev (TEAM123456)"\n'
        printf '     1 valid identities found\n'
        ;;
      two)
        printf '  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Developer ID Application: Example Dev (TEAM123456)"\n'
        printf '  2) BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB "Developer ID Application: Other Dev (TEAM999999)"\n'
        printf '     2 valid identities found\n'
        ;;
      none)
        printf '     0 valid identities found\n'
        ;;
    esac
    ;;
  delete-keychain)
    rm -f -- "${2:-}"
    ;;
esac
EOF

cat >"${fake_bin}/openssl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == 'rand' ]]; then
  printf 'deadbeef0123456789abcdef0123456789abcdef0123456789abcdef01234567\n'
  exit 0
fi
exit 1
EOF

cat >"${fake_bin}/ditto" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '<%s>\n' "$@" >>"${MACOS_TEST_DITTO_LOG}"
touch -- "${@: -1}"
EOF

cat >"${fake_bin}/codesign" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '<%s>\n' "$@" >>"${MACOS_TEST_CODESIGN_LOG}"
case "${1:-}" in
  --verify)
    exit "${MACOS_TEST_CODESIGN_VERIFY_RC:-0}"
    ;;
  -dv)
    case "${MACOS_TEST_CODESIGN_DV_MODE:-valid}" in
      valid)
        cat >&2 <<'OUT'
Executable=/tmp/SampleApp.app/Contents/MacOS/sample
CodeDirectory v=20500 size=100 flags=0x10000(runtime) hashes=1+0 location=embedded
Authority=Developer ID Application: Example Dev (TEAM123456)
Authority=Developer ID Certification Authority
Authority=Apple Root CA
Timestamp=Nov 28, 2026 at 6:00:00 PM
TeamIdentifier=TEAM123456
OUT
        ;;
      no-runtime)
        cat >&2 <<'OUT'
CodeDirectory v=20400 size=100 flags=0x0(none) hashes=1+0 location=embedded
Authority=Developer ID Application: Example Dev (TEAM123456)
Timestamp=Nov 28, 2026 at 6:00:00 PM
TeamIdentifier=TEAM123456
OUT
        ;;
      no-timestamp)
        cat >&2 <<'OUT'
CodeDirectory v=20500 size=100 flags=0x10000(runtime) hashes=1+0 location=embedded
Authority=Developer ID Application: Example Dev (TEAM123456)
TeamIdentifier=TEAM123456
OUT
        ;;
      wrong-authority)
        cat >&2 <<'OUT'
CodeDirectory v=20500 size=100 flags=0x10000(runtime) hashes=1+0 location=embedded
Authority=Apple Development: Example Dev (TEAM123456)
Timestamp=Nov 28, 2026 at 6:00:00 PM
TeamIdentifier=TEAM123456
OUT
        ;;
    esac
    ;;
  -d)
    if [[ "${MACOS_TEST_ENTITLEMENTS_MODE:-clean}" == 'get-task-allow' ]]; then
      printf '<dict><key>com.apple.security.get-task-allow</key><true/></dict>\n'
    else
      printf 'Executable=/tmp/SampleApp.app/Contents/MacOS/sample\n' >&2
    fi
    ;;
  --force)
    exit 0
    ;;
esac
EOF

cat >"${fake_bin}/xcrun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '<%s>\n' "$@" >>"${MACOS_TEST_XCRUN_LOG}"
case "${1:-}:${2:-}" in
  notarytool:submit)
    case "${MACOS_TEST_NOTARY_MODE:-accepted}" in
      accepted)
        printf '{"id":"sub-1234","message":"Successfully received submission info","status":"Accepted"}\n'
        ;;
      invalid)
        printf '{"id":"sub-bad-99","message":"Submission invalid","status":"Invalid"}\n'
        exit 0
        ;;
    esac
    ;;
  notarytool:log)
    printf '{"jobId":"%s","status":"Invalid","issues":[{"message":"Mock issue"}]}\n' "${3:-}"
    ;;
  stapler:staple)
    printf 'The staple and validate action worked!\n'
    ;;
  stapler:validate)
    exit "${MACOS_TEST_STAPLER_VALIDATE_RC:-0}"
    ;;
esac
EOF

cat >"${fake_bin}/spctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '<%s>\n' "$@" >>"${MACOS_TEST_SPCTL_LOG}"
printf 'accepted\nsource=Notarized Developer ID\n'
exit "${MACOS_TEST_SPCTL_RC:-0}"
EOF

cat >"${fake_bin}/hdiutil" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '<%s>\n' "$@" >>"${MACOS_TEST_HDIUTIL_LOG}"
touch -- "${@: -1}"
EOF

cat >"${fake_bin}/cargo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '{"target_directory":"%s"}\n' "${MACOS_TEST_TARGET_DIR}"
EOF

cat >"${fake_bin}/pnpm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '<%s>\n' "$@" >>"${MACOS_TEST_PNPM_LOG}"
printf '<APPLE_SIGNING_IDENTITY=%s>\n' "${APPLE_SIGNING_IDENTITY:-}" >>"${MACOS_TEST_PNPM_LOG}"
printf '<APPLE_SIGNING_IDENTITY_SET=%s>\n' "${APPLE_SIGNING_IDENTITY+yes}" >>"${MACOS_TEST_PNPM_LOG}"
printf '<APPLE_ID_SET=%s>\n' "${APPLE_ID+yes}" >>"${MACOS_TEST_PNPM_LOG}"
printf '<APPLE_PASSWORD=%s>\n' "${APPLE_PASSWORD:-}" >>"${MACOS_TEST_PNPM_LOG}"

target_prefix=''
bundles='all'
prev=''
for arg in "$@"; do
  case "${prev}" in
    --target)
      target_prefix="${arg}/"
      ;;
    --bundles)
      bundles="${arg}"
      ;;
  esac
  prev="${arg}"
done

bundle_dir="${MACOS_TEST_TARGET_DIR}/${target_prefix}release/bundle"
mkdir -p -- "${bundle_dir}/macos/SampleApp.app/Contents/MacOS"
touch -- "${bundle_dir}/macos/SampleApp.app/Contents/MacOS/sample"
if [[ "${bundles}" != 'app' ]]; then
  mkdir -p -- "${bundle_dir}/dmg"
  suffix='aarch64'
  if [[ -n "${target_prefix}" ]]; then
    suffix='universal'
  fi
  touch -- "${bundle_dir}/dmg/SampleApp_1.2.3_${suffix}.dmg"
fi
EOF

cat >"${fake_bin}/toke" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
shift # -v
exec "$@"
EOF

chmod +x "${fake_bin}"/*

export TAURI_MACOS_SECURITY="${fake_bin}/security"
export TAURI_MACOS_OPENSSL="${fake_bin}/openssl"
export TAURI_MACOS_DITTO="${fake_bin}/ditto"
export TAURI_MACOS_CODESIGN="${fake_bin}/codesign"
export TAURI_MACOS_XCRUN="${fake_bin}/xcrun"
export TAURI_MACOS_SPCTL="${fake_bin}/spctl"
export TAURI_MACOS_HDIUTIL="${fake_bin}/hdiutil"
export TAURI_MACOS_CARGO="${fake_bin}/cargo"
export TAURI_MACOS_PNPM="${fake_bin}/pnpm"

export MACOS_TEST_SECURITY_LOG="${test_root}/security.log"
export MACOS_TEST_DITTO_LOG="${test_root}/ditto.log"
export MACOS_TEST_CODESIGN_LOG="${test_root}/codesign.log"
export MACOS_TEST_XCRUN_LOG="${test_root}/xcrun.log"
export MACOS_TEST_SPCTL_LOG="${test_root}/spctl.log"
export MACOS_TEST_HDIUTIL_LOG="${test_root}/hdiutil.log"
export MACOS_TEST_PNPM_LOG="${test_root}/pnpm.log"
export MACOS_TEST_TARGET_DIR="${project_root}/target"

expected_id='Developer ID Application: Example Dev (TEAM123456)'

# 1. setup-keychain.sh and cleanup-keychain.sh
temp_keychain="${test_root}/ci.keychain-db"
github_env="${test_root}/github.env"
setup_out="${test_root}/setup.out"
cert_b64="$(printf 'mock-p12-payload' | base64 | tr -d '\n')"

assert_fails 'setup-keychain accepted missing APPLE_CERTIFICATE' \
  env APPLE_CERTIFICATE='' APPLE_CERTIFICATE_PASSWORD='secret' APPLE_SIGNING_IDENTITY="${expected_id}" \
  "${script_dir}/setup-keychain.sh" --keychain-path "${temp_keychain}" 2>/dev/null

APPLE_CERTIFICATE="${cert_b64}" \
APPLE_CERTIFICATE_PASSWORD='super-secret-p12-pass' \
APPLE_SIGNING_IDENTITY="${expected_id}" \
  "${script_dir}/setup-keychain.sh" \
    --keychain-path "${temp_keychain}" \
    --github-env "${github_env}" >"${setup_out}" 2>&1

assert_contains "${MACOS_TEST_SECURITY_LOG}" '<-f>'
assert_contains "${MACOS_TEST_SECURITY_LOG}" '<pkcs12>'
assert_contains "${MACOS_TEST_SECURITY_LOG}" '<-t>'
assert_contains "${MACOS_TEST_SECURITY_LOG}" '<agg>'
assert_contains "${MACOS_TEST_SECURITY_LOG}" '<set-key-partition-list>'
assert_contains "${github_env}" "TAURI_MACOS_KEYCHAIN_PATH=${temp_keychain}"
assert_not_contains "${setup_out}" 'super-secret-p12-pass'
assert_not_contains "${setup_out}" 'deadbeef0123456789'

assert_fails 'setup-keychain accepted missing signing identity' \
  env MACOS_TEST_IDENTITY_MODE=none \
  APPLE_CERTIFICATE="${cert_b64}" \
  APPLE_CERTIFICATE_PASSWORD='secret' \
  APPLE_SIGNING_IDENTITY="${expected_id}" \
  "${script_dir}/setup-keychain.sh" --keychain-path "${temp_keychain}" 2>/dev/null

"${script_dir}/cleanup-keychain.sh" --keychain-path "${temp_keychain}" >/dev/null
[[ ! -e "${temp_keychain}" ]] || fail 'cleanup-keychain did not remove keychain file'
"${script_dir}/cleanup-keychain.sh" --keychain-path '' >/dev/null

# 2. notarize.sh (local keychain-profile, CI env vars, and failure log retrieval)
sample_app="${test_root}/SampleApp.app"
sample_dmg="${test_root}/SampleApp_1.2.3_aarch64.dmg"
mkdir -p "${sample_app}/Contents/MacOS"
touch "${sample_dmg}"

rm -f "${MACOS_TEST_DITTO_LOG}" "${MACOS_TEST_XCRUN_LOG}" "${MACOS_TEST_CODESIGN_LOG}"
"${script_dir}/notarize.sh" --app "${sample_app}" --keychain-profile 'test-profile' >/dev/null
assert_contains "${MACOS_TEST_DITTO_LOG}" '<--keepParent>'
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<--keychain-profile>'
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<test-profile>'
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<staple>'
assert_contains "${MACOS_TEST_XCRUN_LOG}" "<${sample_app}>"

rm -f "${MACOS_TEST_XCRUN_LOG}" "${MACOS_TEST_CODESIGN_LOG}"
ci_notarize_out="${test_root}/ci-notarize.out"
APPLE_ID='dev@example.com' \
APPLE_TEAM_ID='TEAM123456' \
APPLE_PASSWORD='app-specific-secret-val' \
APPLE_SIGNING_IDENTITY="${expected_id}" \
TAURI_MACOS_KEYCHAIN_PATH="${temp_keychain}" \
  "${script_dir}/notarize.sh" --dmg "${sample_dmg}" >"${ci_notarize_out}" 2>&1
assert_contains "${MACOS_TEST_CODESIGN_LOG}" '<--timestamp>'
assert_contains "${MACOS_TEST_CODESIGN_LOG}" "<${expected_id}>"
assert_contains "${MACOS_TEST_CODESIGN_LOG}" "<${temp_keychain}>"
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<--apple-id>'
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<staple>'
assert_not_contains "${ci_notarize_out}" 'app-specific-secret-val'

rm -f "${MACOS_TEST_XCRUN_LOG}"
fail_out="${test_root}/notarize-fail.out"
assert_fails 'notarize.sh accepted Invalid status' \
  env MACOS_TEST_NOTARY_MODE=invalid \
  "${script_dir}/notarize.sh" --app "${sample_app}" --keychain-profile 'test-profile' >"${fail_out}" 2>&1
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<log>'
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<sub-bad-99>'
assert_not_contains "${MACOS_TEST_XCRUN_LOG}" '<staple>'
assert_contains "${fail_out}" 'Mock issue'

assert_fails 'notarize.sh accepted missing credentials' \
  env -u APPLE_NOTARY_PROFILE -u APPLE_ID -u APPLE_TEAM_ID -u APPLE_PASSWORD \
  "${script_dir}/notarize.sh" --app "${sample_app}" 2>/dev/null

# 3. verify.sh
"${script_dir}/verify.sh" --app "${sample_app}" --dmg "${sample_dmg}" --expected-identity "${expected_id}" >/dev/null
assert_fails 'verify.sh accepted missing Hardened Runtime flag' \
  env MACOS_TEST_CODESIGN_DV_MODE=no-runtime \
  "${script_dir}/verify.sh" --app "${sample_app}" 2>/dev/null
assert_fails 'verify.sh accepted missing secure timestamp' \
  env MACOS_TEST_CODESIGN_DV_MODE=no-timestamp \
  "${script_dir}/verify.sh" --app "${sample_app}" 2>/dev/null
assert_fails 'verify.sh accepted non-Developer-ID authority' \
  env MACOS_TEST_CODESIGN_DV_MODE=wrong-authority \
  "${script_dir}/verify.sh" --app "${sample_app}" 2>/dev/null
assert_fails 'verify.sh accepted get-task-allow entitlement' \
  env MACOS_TEST_ENTITLEMENTS_MODE=get-task-allow \
  "${script_dir}/verify.sh" --app "${sample_app}" 2>/dev/null
assert_fails 'verify.sh accepted DMG missing secure timestamp' \
  env MACOS_TEST_CODESIGN_DV_MODE=no-timestamp \
  "${script_dir}/verify.sh" --dmg "${sample_dmg}" 2>/dev/null
assert_fails 'verify.sh ignored spctl rejection' \
  env MACOS_TEST_SPCTL_RC=3 \
  "${script_dir}/verify.sh" --dmg "${sample_dmg}" 2>/dev/null

# 4. tauri-build.sh
rm -rf "${project_root}/target"
rm -f "${MACOS_TEST_PNPM_LOG}" "${MACOS_TEST_XCRUN_LOG}" "${MACOS_TEST_SPCTL_LOG}"
(
  cd -- "${project_root}"
  TAURI_MACOS_NOTARIZE_DMG=0 \
  APPLE_SIGNING_IDENTITY='' \
  APPLE_ID='' \
  APPLE_PASSWORD='' \
  APPLE_TEAM_ID='' \
    "${script_dir}/tauri-build.sh" build --target universal-apple-darwin -- --locked
)
assert_contains "${MACOS_TEST_PNPM_LOG}" '<universal-apple-darwin>'
assert_contains "${MACOS_TEST_PNPM_LOG}" '<APPLE_SIGNING_IDENTITY_SET=>'
assert_contains "${MACOS_TEST_PNPM_LOG}" '<APPLE_ID_SET=>'
[[ ! -e "${MACOS_TEST_XCRUN_LOG}" ]] || fail 'tauri-build.sh notarized DMG when TAURI_MACOS_NOTARIZE_DMG=0'

rm -rf "${project_root}/target"
rm -f "${MACOS_TEST_PNPM_LOG}" "${MACOS_TEST_XCRUN_LOG}" "${MACOS_TEST_SPCTL_LOG}" "${MACOS_TEST_CODESIGN_LOG}"
(
  cd -- "${project_root}"
  TAURI_MACOS_NOTARIZE_DMG=1 \
  APPLE_SIGNING_IDENTITY="${expected_id}" \
  APPLE_ID='dev@example.com' \
  APPLE_TEAM_ID='TEAM123456' \
  APPLE_PASSWORD='secret' \
    "${script_dir}/tauri-build.sh" build --target universal-apple-darwin -- --locked >/dev/null
)
assert_contains "${MACOS_TEST_CODESIGN_LOG}" "<${project_root}/target/universal-apple-darwin/release/bundle/dmg/SampleApp_1.2.3_universal.dmg>"
assert_contains "${MACOS_TEST_XCRUN_LOG}" '<staple>'
assert_contains "${MACOS_TEST_SPCTL_LOG}" '<--type>'
assert_contains "${MACOS_TEST_SPCTL_LOG}" '<context:primary-signature>'

# 5. release-local.sh (host default, --universal, auto-detect identity, and Make target)
rm -rf "${project_root}/target"
rm -f "${MACOS_TEST_PNPM_LOG}" "${MACOS_TEST_HDIUTIL_LOG}" "${MACOS_TEST_XCRUN_LOG}"
TAURI_PACKAGING_UNAME_S=Darwin \
TAURI_PACKAGING_MACHINE=arm64 \
APPLE_PASSWORD='must-not-reach-tauri' \
  "${script_dir}/release-local.sh" \
    --project-root "${project_root}" \
    --keychain-profile 'local-profile' \
    --toke "${fake_bin}/toke" \
    --pnpm "${fake_bin}/pnpm" >/dev/null
assert_contains "${MACOS_TEST_PNPM_LOG}" '<--bundles>'
assert_contains "${MACOS_TEST_PNPM_LOG}" '<app>'
assert_not_contains "${MACOS_TEST_PNPM_LOG}" '<universal-apple-darwin>'
assert_contains "${MACOS_TEST_PNPM_LOG}" "<APPLE_SIGNING_IDENTITY=${expected_id}>"
assert_contains "${MACOS_TEST_PNPM_LOG}" '<APPLE_PASSWORD=>'
assert_contains "${MACOS_TEST_HDIUTIL_LOG}" "<${project_root}/target/release/bundle/dmg/SampleApp_1.2.3_aarch64.dmg>"

rm -rf "${project_root}/target"
rm -f "${MACOS_TEST_PNPM_LOG}" "${MACOS_TEST_HDIUTIL_LOG}"
TAURI_PACKAGING_UNAME_S=Darwin \
TAURI_PACKAGING_MACHINE=arm64 \
  "${script_dir}/release-local.sh" \
    --project-root "${project_root}" \
    --universal \
    --keychain-profile 'local-profile' \
    --toke "${fake_bin}/toke" \
    --pnpm "${fake_bin}/pnpm" >/dev/null
assert_contains "${MACOS_TEST_PNPM_LOG}" '<universal-apple-darwin>'
assert_contains "${MACOS_TEST_HDIUTIL_LOG}" "<${project_root}/target/universal-apple-darwin/release/bundle/dmg/SampleApp_1.2.3_universal.dmg>"

assert_fails 'release-local.sh accepted ambiguous signing identities' \
  env TAURI_PACKAGING_UNAME_S=Darwin MACOS_TEST_IDENTITY_MODE=two \
  "${script_dir}/release-local.sh" \
    --project-root "${project_root}" \
    --keychain-profile 'local-profile' 2>/dev/null

makefile="${project_root}/Makefile"
cat >"${makefile}" <<EOF
TAURI_PACKAGING_PROJECT_ROOT := \$(CURDIR)
TAURI_PACKAGING_TOKE := ${fake_bin}/toke
TAURI_PACKAGING_PNPM := ${fake_bin}/pnpm
include ${packaging_dir}/tauri.mk
EOF

dry_run="$(make --no-print-directory -n -C "${project_root}" release-macos)"
[[ "${dry_run}" == *'/macos/release-local.sh'* ]] || fail 'make release-macos did not invoke release-local.sh'
dry_run_universal="$(make --no-print-directory -n -C "${project_root}" release-macos TAURI_MACOS_UNIVERSAL=1)"
[[ "${dry_run_universal}" == *'--universal'* ]] || fail 'make release-macos TAURI_MACOS_UNIVERSAL=1 did not pass --universal'

echo 'macOS signing/notarization shell tests passed'
