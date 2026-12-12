# Template: scripts/build-release.sh fills in the version and the checksum of each release.
cask "lectern-markdown" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/vgromou/lectern/releases/download/v#{version}/Lectern-Markdown-#{version}.dmg"
  name "Lectern Markdown"
  desc "Markdown reader with rendered view, raw-source editing and Quick Look preview"
  homepage "https://github.com/vgromou/lectern"

  depends_on macos: ">= :tahoe"

  app "Lectern Markdown.app"

  zap trash: [
    "~/Library/Application Scripts/app.lectern.markdown.quicklook",
    "~/Library/Containers/app.lectern.markdown.quicklook",
    "~/Library/Preferences/app.lectern.markdown.plist",
    "~/Library/Saved Application State/app.lectern.markdown.savedState",
  ]
end
