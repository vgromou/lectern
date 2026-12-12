# Template: scripts/build-release.sh fills in the version and the checksum of each release.
cask "lectern-json" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/vgromou/lectern/releases/download/v#{version}/Lectern-JSON-#{version}.dmg"
  name "Lectern JSON"
  desc "JSON reader with tree view, raw-source editing and Quick Look preview"
  homepage "https://github.com/vgromou/lectern"

  depends_on macos: ">= :tahoe"

  app "Lectern JSON.app"

  zap trash: [
    "~/Library/Application Scripts/app.lectern.json.quicklook",
    "~/Library/Containers/app.lectern.json.quicklook",
    "~/Library/Preferences/app.lectern.json.plist",
    "~/Library/Saved Application State/app.lectern.json.savedState",
  ]
end
