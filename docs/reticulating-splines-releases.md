# Reticulating Splines desktop releases

The manual **Reticulating Splines desktop builds** workflow builds the selected branch commit on native GitHub runners. Use `reticulating-splines`; every job checks out the same immutable workflow SHA. It produces Windows x64/ARM64 ZIPs, Linux x64/ARM64 tarballs, and a universal Intel/Apple Silicon macOS DMG. The workflow stores artifacts and verification reports; it does not publish releases or change tags automatically.

The workflow adapts the upstream `package.yml`, `build_native.py`, `build_desktop_release.py`, FluidSynth build, Godot setup and optional Apple-signing helpers. The exporter uses `--reticulating-splines` to include the fork's name, replacement packs, public provenance, MIT/asset/dependency licenses and corresponding FluidSynth sources. Original game imports and personal profiles are never packaging inputs. Release assets come from the committed tree.

Windows and Linux packages use a writable `data` directory next to the executable. On macOS the replacement packs and their licenses are inside the signed application under `Contents/Resources`; personal cities and settings stay in the existing Godot user profile. Existing personal and legacy packs take precedence over bundled defaults. The fork keeps the existing OpenSC2K profile name for compatibility.

Each archive has a SHA-256 entry in `SHA256SUMS.txt` and its build commit is recorded in `build-info.json`. Every completed archive is extracted or mounted and verified before a native startup and replacement-pack manifest/reference check. macOS is tested on separate Intel and Apple Silicon runners. Tests use Dummy audio and disposable runners/profiles. Startup checks do not replace graphical playtesting or prove compatibility with every Linux distribution.

## macOS graphics compatibility

macOS defaults to the Compatibility (OpenGL) renderer. Reports from Apple M4
systems running macOS 27.0.1 describe grayscale indexed DOS graphics and a
`version_get_shader` null-version error in rs.4/rs.5 with the Metal renderer.
The correct PNG export reported alongside this failure points to the GPU
palette path; the trailing error alone does not identify the failing shader.
Using the existing Compatibility renderer is a workaround, not a verified
Metal compiler fix. A graphical test on the affected Mac is still required.
The Metal path remains available for diagnosis with `--rendering-method mobile
--rendering-driver metal`; `--rendering-method gl_compatibility` selects the
workaround explicitly on older releases as well.

Missing DOS toolbar artwork is a separate issue: incomplete graphics imports
now use the bundled replacement toolbar when available. Supplied original
toolbar images, city sprites and their palettes keep precedence. No reimport
is needed for this fallback.

## macOS signing

`none` creates an ad-hoc-signed preview. It is not Apple-notarized and Gatekeeper can require user approval. `optional` signs and notarizes only when the required repository secrets exist; `required` fails if any are absent. The upstream maintainer's certificate cannot be reused. Configure your own `MACOS_CERTIFICATE_P12`, `MACOS_CERTIFICATE_PASSWORD`, `APPLE_API_KEY_P8`, `APPLE_API_KEY_ID` and `APPLE_API_ISSUER_ID` through GitHub Secrets, never in source or chat. See `ci.md` for the inherited signing setup.

## Mac updates from GitHub (planned for Beta 4)

Beta 3 users must install the first updater-enabled Universal DMG manually and launch the app from Applications. Subsequent versions can use the existing optional GitHub check. The game offers the native updater only when the exact tag has both the Universal DMG and `ReticulatingSplines-macos.xml`. Keep both files in the release. A legacy release without a feed still opens the normal download page. Sparkle 2.11 requires macOS 12 or later. Intel users on macOS 11 retain the browser download. The game's own OS requirements still apply.

The desktop workflow embeds [Sparkle](https://sparkle-project.org/documentation/) and its license. It checks the archive digest before extraction, tests the local signing format against Sparkle with a disposable key and starts the bundled helper offline on both Mac architectures. The updater uses the existing RS check schedule. It requires a signed feed for this bundle ID and a signed archive before extraction. It can only target the enclosing game. The Apple signing choice above is independent of the Ed25519 update key.

Before the first rollout, test a real transition between two disposable builds on Intel and Apple Silicon. Check cancellation, refusal of a damaged download, installation from Applications, relaunch into the advertised version, and preservation of a test profile with an imported pack and saved city. Check that the normal save and multiplayer protections remain effective. Do not count the offline helper check as an installation test.

For each approved release, finish signing and stapling the DMG first. Verify the commit, package names, smoke reports and hashes. Use `tools/sign_rs_macos.py PACKAGES --commit FULL_SHA --version 1.0.0-beta.4 --sign-with-notes PLAIN_TEXT_FILE` with the matching base64 Ed25519 seed on protected standard input. The Python signing environment needs `cryptography>=41`. Keep the private key and its recovery copy outside source, artifacts and CI. A fork must supply its own public key in `tools/macos/update-public-key.txt` and change the repository and bundle identity. Never silently replace a shipped key.

Run the same command without `--sign-with-notes` to verify the final files without accessing any private key. Add the printed feed hash to the final checksum list. Attach the unchanged XML alongside the DMG under the matching GitHub tag, then recheck both downloaded files with the verifier. Release assets cannot be edited in place. Sign a new version for any change. The signing tool performs no uploads.

## Windows updates from GitHub (planned for Beta 4)

Install the first enabled ZIP manually in a writable folder. Keep the whole package together, including `RSUpdater.exe` and `SHA256SUMS.txt`. From the main menu, check for updates, review the signed notes, download the ZIP and explicitly confirm installation and restart. Missing release assets, legacy packages and developer installations marked with `LOCAL-BUILD.json` retain the browser download. There is no background installation or privilege elevation.

The desktop job needs Go 1.25 or newer. It cross-compiles the standalone helper for x64 and ARM64 from the archived commit with the pinned public key. Both Windows jobs run the helper tests and verify the actual packaged inventory before the game smoke test. Keep the file allowlist in `tools/windows-updater/package.go` in sync with any new program files.

After both ZIPs pass verification, run `python tools/sign_rs_windows.py PACKAGES --commit FULL_SHA --version 1.0.0-beta.4 --sign-with-notes PLAIN_TEXT_FILE` locally. Use the same protected standard input and release key as for macOS. The Windows signature covers a Windows-specific prefix, version, architecture, size, SHA-256 and plain-text notes. Run again without `--sign-with-notes` to verify. Include both printed hashes in the final checksums and attach `ReticulatingSplines-windows-x64.json` and `ReticulatingSplines-windows-arm64.json` beside the matching ZIPs on the same tag. Verify the downloaded files again. Never include a private key in CI or a package.

Before release, exercise a signed update on each architecture using disposable cities and a pending cloud queue. Check cancel, interrupted transfer, modified local files, normal shutdown and restart. Only unchanged inventoried program files and shipped packs may be replaced. The helper keeps replaced files under `.rs-update-*/previous` and reverses the moves on a detected installation or process creation failure. These are partial backups, not complete installations. Keep them until the new game starts correctly. After a power loss, preserve the folder and personal data before repairing from a clean ZIP.

## Publishing

After the authorized build and its native smoke jobs pass, download `rs-desktop-packages`, verify its recorded commit and hashes, and publish an explicitly approved tag/version with the matching archives, checksums and build metadata. Keep prior release tags and assets unchanged. Clearly label non-notarized macOS previews and the tested platforms in the release notes. Run applicable project validation and retain unchanged evidence instead of repeating unrelated checks.

This workflow and the fork-specific packaging adaptation were implemented with Codex assistance.

## Reusing native build artifacts

For packaging-only corrections, `native_run` may name an earlier run of this repository's RS workflow. The package job requires all five native jobs to have succeeded and compares the native source, game tree and native/FluidSynth build recipes with that run's exact commit. Only export-preset differences are exempt from the game-tree comparison. A mismatch fails before artifact reuse. Leave the input empty to compile all libraries normally. Artifact reuse changes neither the published source commit nor the required package smoke checks.
