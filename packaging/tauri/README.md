# Shared Tauri packaging

This directory provides platform-aware build and install targets for Tauri 2 projects that include
`synthlabs/utils`.

Projects set the shared variables and include the Make fragment:

```make
TAURI_PACKAGING_PROJECT_ROOT := $(CURDIR)
TAURI_PACKAGING_PASSTHROUGH_VARS := ENABLE_INTERNAL APP_LOG
include utils/packaging/tauri/tauri.mk
```

The include defines `build`, `build-internal`, `install`, `install-internal`, and `release-macos`.
An existing local package can be installed with `TAURI_PACKAGING_INSTALL_ARTIFACT=/path/to/package`.

Consumers may also set `TAURI_PACKAGING_TOKE`, `TAURI_PACKAGING_PNPM`,
`TAURI_PACKAGING_POWERSHELL`, `TAURI_PACKAGING_MAKE_COMMAND`, and
`TAURI_PACKAGING_CONTAINER_RUNTIME` to override tool commands. `TAURI_PACKAGING_PASSTHROUGH_VARS`
is a space-separated allowlist of existing environment variable names that may cross the Arch
container boundary; their values are never accepted as Make-fragment configuration.

Arch projects keep their descriptors under `packaging/arch/` and their AUR template under
`packaging/aur/PKGBUILD.in`. The local PKGBUILD may define:

```bash
_tauri_binary=example
_tauri_expected_files=(
  usr/bin/example
  usr/share/applications/example.desktop
)
_tauri_smoke_enabled=1
_tauri_smoke_timeout=15
_tauri_smoke_env=('WEBKIT_DISABLE_COMPOSITING_MODE=1')
```

The shared Arch helpers set `TAURI_PACKAGING_SOURCE_DIR`, `TAURI_PACKAGING_PKGVER`, and
`TAURI_PACKAGING_PKGREL` while evaluating and building the local PKGBUILD.

## AUR SSH validation

`aur/container-publish.sh --check-access` accepts the same arguments as publication and runs
only `git ls-remote` after configuring the container account and SSH files. It does not create
commits or push. The account's registered home and `HOME` both point to the temporary builder
home, where the supplied SSH directory is installed with private permissions.

Run `bash utils/packaging/tauri/aur/container-ssh.test.sh` from a consuming checkout to test new
and existing container accounts against a local SSH server. The fixtures verify trusted access,
reject a different host key, and leave the empty remote unchanged. Docker is required;
`CONTAINER_RUNTIME` can select another compatible container command.

## macOS Developer ID signing, notarization, and stapling

`macos/` provides reusable scripts for signing, notarizing, stapling, and verifying both `.app`
bundles and `.dmg` disk images locally and in GitHub Actions:

- `macos/release-local.sh` (invoked by `make release-macos`): builds the host-architecture signed
  `.app` (or universal with `TAURI_MACOS_UNIVERSAL=1` / `--universal`), notarizes and staples the
  `.app` using `APPLE_NOTARY_PROFILE` (`xcrun notarytool store-credentials`), packages the stapled
  `.app` into a UDZO `.dmg`, signs with `--timestamp`, notarizes and staples the `.dmg`, and runs
  `macos/verify.sh`.
- `macos/setup-keychain.sh` and `macos/cleanup-keychain.sh`: create and tear down a temporary CI
  keychain from `APPLE_CERTIFICATE` (base64 `.p12`), `APPLE_CERTIFICATE_PASSWORD`, and
  `APPLE_SIGNING_IDENTITY`.
- `macos/tauri-build.sh`: `tauriScript` wrapper for `tauri-apps/tauri-action@v1` that forwards to
  `pnpm tauri`, then (when `TAURI_MACOS_NOTARIZE_DMG=1`) signs with `--timestamp`, notarizes,
  staples, and verifies the `.dmg` and `.app` before release upload.
- `macos/notarize.sh` and `macos/verify.sh`: standalone notarization/stapling (with automatic
  `notarytool log` retrieval on failure) and strict `codesign`/`stapler`/`spctl` validation.
