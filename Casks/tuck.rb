cask "tuck" do
  version "0.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/shivamdevs/tuck/releases/download/v#{version}/Tuck-#{version}.zip"
  name "Tuck"
  desc "Keyboard-first clipboard history with Touch ID-locked secrets"
  homepage "https://github.com/shivamdevs/tuck"

  depends_on macos: ">= :sonoma"

  app "Tuck.app"
  binary "#{appdir}/Tuck.app/Contents/Helpers/tuck"

  # Releases are signed ad hoc until there is a Developer ID. Without this,
  # Gatekeeper refuses to open the app downloaded by Homebrew.
  postflight do
    system_command "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "#{appdir}/Tuck.app"]
  end

  uninstall quit: "io.github.shivamdevs.tuck"

  zap trash: [
    "~/Library/Application Support/Tuck",
    "~/Library/Preferences/io.github.shivamdevs.tuck.plist",
  ]
end
