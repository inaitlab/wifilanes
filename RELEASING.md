# Releasing WiFi Lanes

Distribution: a signed, notarized DMG on GitHub Releases (github.com/inaitlab/wifilanes), plus a
Homebrew cask in your own tap (github.com/inaitlab/homebrew-tap).

## One-time setup

1. **Developer ID certificate.** Xcode › Settings › Accounts › select your team › Manage
   Certificates… › **+** › **Developer ID Application**. Only the team's Account Holder can create
   it. Check: `security find-identity -v -p codesigning` lists "Developer ID Application: …".
   Back up the certificate with its private key (Keychain Access › export .p12) somewhere safe.
2. **Notarization credentials.** Create an app-specific password at account.apple.com › Sign-In and
   Security › App-Specific Passwords, then:
   ```bash
   xcrun notarytool store-credentials wifilanes-notary \
       --apple-id <your Apple ID email> --team-id 3GYFC32TY6
   ```
   (It prompts for the app-specific password and stores it in the keychain.)
3. **GitHub.** Done: `inaitlab/wifilanes` (only `main` is pushed; the local `dev-history` branch
   stays private) and `inaitlab/homebrew-tap` (local clone at `~/ios/homebrew-tap`).

## Each release

1. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in `project.yml`, commit.
2. `tools/release.sh`: runs the tests, archives, signs with Developer ID, notarizes and staples
   the app and the DMG, and checks Gatekeeper. Takes a few minutes, mostly waiting for Apple.
3. Tag and publish:
   ```bash
   git tag v<version> && git push --tags
   gh release create v<version> build/release/WiFiLanes-<version>.dmg --title "WiFi Lanes <version>" --notes "…"
   ```
4. In the tap, set `version` and `sha256` (printed by the script) in `Casks/wifi-lanes.rb`, push.
   For 1.1, also add the `wifi-lanes` command below the `app` line (1.0 doesn't contain it):
   `binary "#{appdir}/WiFi Lanes.app/Contents/Resources/wifi-lanes"`
5. Check on a clean account or Mac: `brew tap inaitlab/tap && brew trust inaitlab/tap && brew install --cask wifi-lanes`, open the app,
   grant Location, and confirm network names appear.

`tools/release.sh --local` runs the same build and packaging without Developer ID or
notarization, to check the pipeline. That DMG only runs on your own Macs.

## Notes

- Gatekeeper: a DMG that isn't notarized shows "cannot be opened" on other Macs. Never ship one.
- The main `homebrew/cask` repo needs a notable project (roughly 75+ GitHub stars); until then, use
  the tap.
- Users who change the bundle ID lose settings and Location permission; keep
  `io.github.inaitlab.wifilanes`.
