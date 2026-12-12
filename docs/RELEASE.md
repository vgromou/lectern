# Releasing Lectern

Everything below runs on a Mac with Xcode 27. Build output stays in `~/Library/Developer/Xcode/DerivedData/Lectern/release` (set `LECTERN_RELEASE_DIR` to change it).

## 1. Version

Set `MARKETING_VERSION` (and bump `CURRENT_PROJECT_VERSION`) in `project.yml`, then commit.

## 2. Build and sign

Signing for distribution needs a paid Apple Developer account with two certificates in the login keychain: **Developer ID Application** (apps, disk images) and **Developer ID Installer** (the package).

```sh
scripts/build-release.sh --sign "Developer ID Application: Your Name (TEAMID)" --team TEAMID
scripts/make-pkg.sh --sign "Developer ID Installer: Your Name (TEAMID)"
```

Without `--sign` the scripts make ad-hoc signed builds for local testing; Gatekeeper blocks those on other Macs.

Result:

- `apps/Lectern Markdown.app`, `apps/Lectern JSON.app`, `apps/Lectern XML.app` (universal, arm64 and x86_64, hardened runtime when signed);
- `dmg/Lectern-Markdown-<version>.dmg` and the same for JSON and XML;
- `pkg/Lectern-<version>.pkg` with a choice of the three apps;
- `casks/lectern-*.rb` with the version and checksums filled in.

## 3. Notarise

Store the credentials once (an app-specific password from appleid.apple.com, or an App Store Connect API key):

```sh
xcrun notarytool store-credentials lectern --apple-id "you@example.com" --team-id TEAMID
```

Then submit each disk image and the package, wait, and staple the ticket:

```sh
cd ~/Library/Developer/Xcode/DerivedData/Lectern/release
for f in dmg/*.dmg pkg/*.pkg; do
  xcrun notarytool submit "$f" --keychain-profile lectern --wait
  xcrun stapler staple "$f"
done
spctl --assess --type open --context context:primary-signature -v dmg/*.dmg
spctl --assess --type install -v pkg/*.pkg
```

If a submission is rejected, `xcrun notarytool log <submission-id> --keychain-profile lectern` lists the reasons. Stapling changes the disk images, so recompute the cask checksums afterwards (`shasum -a 256 dmg/*.dmg`) and update `casks/*.rb`.

## 4. Publish

1. Tag the commit: `git tag v<version> && git push origin v<version>`.
2. Create a GitHub release for the tag and upload the three `.dmg` files and the `.pkg`.
3. Homebrew: copy `casks/*.rb` into the tap (`Casks/` of `vgromou/homebrew-lectern`, or a pull request to `homebrew/cask`), then check with `brew audit --cask --new lectern-markdown` and `brew install --cask lectern-markdown`.

## Checks before publishing

- `xcodebuild -scheme LecternAll -destination 'platform=macOS' build test` and `swift test --package-path LecternKit` pass.
- Each app opens every file in `Samples/` in English and Russian (`-AppleLanguages "(ru)"`).
- `qlmanage -p Samples/<file>` shows the Lectern preview after the app has been launched once from `/Applications`.
