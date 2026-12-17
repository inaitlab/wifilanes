# Homebrew cask for WiFi Lanes. Copy to github.com/inaitlab/homebrew-tap as Casks/wifi-lanes.rb,
# then: brew tap inaitlab/tap && brew trust inaitlab/tap && brew install --cask wifi-lanes
# On each release, update `version` and `sha256` (tools/release.sh prints the SHA-256).
cask "wifi-lanes" do
  version "1.0"
  sha256 "08020b9c862a032ff2de9a45c9aad007bbb0b3711f6f6e4dc8784ccb0c8761b0"

  url "https://github.com/inaitlab/wifilanes/releases/download/v#{version}/WiFiLanes-#{version}.dmg"
  name "WiFi Lanes"
  desc "Menu bar Wi-Fi channel advisor"
  homepage "https://github.com/inaitlab/wifilanes"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "WiFi Lanes.app"

  zap trash: [
    "~/Library/Preferences/io.github.inaitlab.wifilanes.plist",
    "~/Library/Saved Application State/io.github.inaitlab.wifilanes.savedState",
  ]
end
