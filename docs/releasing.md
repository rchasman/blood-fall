# Release BloodFall for Apple Silicon

Use a Mac with macOS 15 or later, Xcode, Blood 0.0.30 and the GitHub CLI. Run the commands from the repository root.

## Set up Apple credentials

1. In Keychain Access, select **My Certificates**. Find the **Developer ID Application** certificate. Expand it and confirm that it has a private key. Select the certificate and key, then choose **File > Export Items**. Save the password-protected `.p12` file outside the repository.
2. Run `security find-identity -v -p codesigning`. Copy the full name that starts with `Developer ID Application:`. Do not copy the quotes or hash.
3. In App Store Connect, open **Users and Access > Integrations > App Store Connect API**. Create a team key with the Developer or Admin role. Record the key ID and issuer ID. Download the `.p8` file once and store it securely outside the repository.

## Configure GitHub Actions

Run `gh auth login` if necessary. Replace the example paths with your file paths. The two `base64` commands send the encoded files directly to GitHub. For the other four commands, enter the value at the prompt.

| Repository secret | Value | Command |
| --- | --- | --- |
| `MACOS_CERT_P12_BASE64` | Certificate and private key | `base64 -i ~/Keys/BloodFall.p12` &#124; `gh secret set MACOS_CERT_P12_BASE64` |
| `MACOS_CERT_PASSWORD` | Export password | `gh secret set MACOS_CERT_PASSWORD` |
| `MACOS_CODESIGN_IDENTITY` | Full Developer ID Application name | `gh secret set MACOS_CODESIGN_IDENTITY` |
| `APPLE_NOTARY_KEY_P8_BASE64` | App Store Connect private key | `base64 -i ~/Keys/AuthKey.p8` &#124; `gh secret set APPLE_NOTARY_KEY_P8_BASE64` |
| `APPLE_NOTARY_KEY_ID` | Key ID | `gh secret set APPLE_NOTARY_KEY_ID` |
| `APPLE_NOTARY_ISSUER_ID` | Team issuer ID | `gh secret set APPLE_NOTARY_ISSUER_ID` |

### Optional Homebrew tap

Create a fine-grained personal access token restricted to `rchasman/homebrew-tap` with **Contents: Read and write**. Run `gh secret set HOMEBREW_TAP_TOKEN` in the BloodFall repository and paste the token at the prompt.

After publishing a stable release, the workflow copies the generated cask to `Casks/bloodfall.rb` in the tap and pushes a commit only if the file changed. Prereleases skip the update. If the secret is unset, the workflow logs a notice and leaves the release published.

Once the tap contains the cask, install it with:

```sh
brew install --cask rchasman/tap/bloodfall
```

## Check the package locally

```sh
./scripts/package-release.sh --version 1.0.0 --skip-notarize --allow-dev-sign
(cd dist/release && shasum -a 256 -c SHA256SUMS.txt)
hdiutil verify dist/release/BloodFall-arm64.dmg
ruby -c dist/homebrew/Casks/bloodfall.rb
```

`scripts/package-release.sh` renders `dist/homebrew/Casks/bloodfall.rb` with the versioned DMG's SHA-256 from `SHA256SUMS.txt`. The cask stays outside `dist/release/` so it is not uploaded as a release asset.

This dry run uses local signing or an ad-hoc signature. It does not require a Developer ID or contact the Apple notary service. Do not distribute these files. Each build replaces `dist/release/`.

The bundler signs the app and CLI with `scripts/BloodFall.entitlements` and checks the signed permissions for microphone input and Apple Events. Release builds use the hardened runtime. These permissions let macOS ask for consent. They do not grant consent.

## Publish a release

Check that the intended commit passed CI. From that commit, run:

```sh
git tag -a v1.0.0 -m "BloodFall v1.0.0" && git push origin v1.0.0
```

Only tags in the form `vMAJOR.MINOR.PATCH` are stable. The workflow publishes other valid tags, such as `v1.1.0-rc.1`, as prereleases with `--prerelease --latest=false`. They do not change the website download.

Watch **Actions > Release**. The test gate runs core, simulator and voice model installer tests without downloaded models. The workflow checks the tagged code, signs the app and CLI, and submits both to Apple. It staples the app ticket before it creates the ZIP and disk image. It then signs, notarizes and staples the disk image. Apple stores the CLI ticket online.

If the run fails before publication, correct the problem and run **Release** with the existing tag. A run cannot overwrite an existing release.

| File | Contents |
| --- | --- |
| `BloodFall-1.0.0-macos-arm64.zip` | App bundle |
| `BloodFall-1.0.0-macos-arm64.dmg` | App and Applications shortcut |
| `BloodFall-arm64.dmg` | Exact copy of the versioned disk image |
| `blood-fall-1.0.0-macos-arm64.tar.gz` | CLI, license and third-party notices |
| `SHA256SUMS.txt` | SHA-256 checksums for all four archives |

The website's `/download` link uses [the latest disk image](https://github.com/rchasman/blood-fall/releases/latest/download/BloodFall-arm64.dmg). GitHub resolves `latest` to the current release. Keep the `BloodFall-arm64.dmg` name in every release so the website needs no version update.

## Test the notarized disk image

1. Use a clean account on an Apple Silicon Mac with macOS 15. Download the published DMG in Safari. For a prerelease, use its release page, not `/download`.
2. Check the DMG against `SHA256SUMS.txt`. Open it and drag BloodFall to Applications. Eject the disk image.
3. Open BloodFall from Applications. Confirm that Gatekeeper allows the app without a security override. Check that `Contents/Resources` contains `LICENSE` and `THIRD_PARTY_NOTICES.md`.
4. Start voice input and use an action that sends an Apple Event to another app. Confirm that macOS asks for Microphone and Automation access. Grant access and verify both actions work.

## Automated Website Transcreation

`.github/workflows/i18n.yml` runs `./scripts/sync-site-locales.sh sync` whenever `site/index.html` changes on `main` (or when started manually via `workflow_dispatch`) and opens an `i18n/sync` pull request with updated `site/.translator/` catalogs and all 29 localized `site/<lang>/index.html` pages.

It authenticates to your hosted `translator-agent` service (`https://translate.translator-agent.com`) using `TRANSLATOR_API_KEY` on `rchasman/blood-fall` (already configured with a random `ta_owner_...` key stored in your macOS login keychain under `translator-agent-owner-key`).

To make the hosted `translator-agent/api` deployment run on Vercel AI Gateway and grant free comp access to your own projects while charging everyone else (`402 payment_required`), set these two environment variables on your `translator-agent` API Vercel project:

| Vercel env var (`translator-agent/api`) | Value |
| --- | --- |
| `AI_GATEWAY_API_KEY` | Your Vercel AI Gateway key (defaults to `openai/gpt-6.2-sol`; override with `AI_GATEWAY_MODEL`). |
| `TRANSLATOR_FREE_API_KEYS` | The `ta_owner_...` key from `security find-generic-password -a "$USER" -s translator-agent-owner-key -w`. |

