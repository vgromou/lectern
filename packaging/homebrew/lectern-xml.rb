# Template: scripts/build-release.sh fills in the version and the checksum of each release.
cask "lectern-xml" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/vgromou/lectern/releases/download/v#{version}/Lectern-XML-#{version}.dmg"
  name "Lectern XML"
  desc "XML and property list reader with raw-source editing and Quick Look preview"
  homepage "https://github.com/vgromou/lectern"

  depends_on macos: ">= :tahoe"

  app "Lectern XML.app"

  zap trash: [
    "~/Library/Application Scripts/app.lectern.xml.quicklook",
    "~/Library/Containers/app.lectern.xml.quicklook",
    "~/Library/Preferences/app.lectern.xml.plist",
    "~/Library/Saved Application State/app.lectern.xml.savedState",
  ]
end
