#!/bin/sh
# Rewrites Casks/tuck.rb for a release. Usage: scripts/update-cask.sh 0.1.0 <sha256>
set -eu
cd "$(dirname "$0")/.."
version=${1#v}
sha=$2
cat > Casks/tuck.rb <<RUBY
cask "tuck" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/shivamdevs/tuck/releases/download/v#{version}/Tuck-#{version}.zip"
  name "Tuck"
  desc "Keyboard-first clipboard history with Touch ID-locked secrets"
  homepage "https://github.com/shivamdevs/tuck"

  depends_on macos: :sonoma

  app "Tuck.app"
  binary "#{appdir}/Tuck.app/Contents/Helpers/tuck"
  zsh_completion "#{appdir}/Tuck.app/Contents/Resources/completions/_tuck"
  bash_completion "#{appdir}/Tuck.app/Contents/Resources/completions/tuck.bash"
  fish_completion "#{appdir}/Tuck.app/Contents/Resources/completions/tuck.fish"

  # Releases are signed ad hoc until there is a Developer ID. Without this,
  # Gatekeeper refuses to open the app downloaded by Homebrew.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/Tuck.app"]
  end

  uninstall quit: "io.github.shivamdevs.tuck"

  zap trash: [
    "~/Library/Application Support/Tuck",
    "~/Library/Preferences/io.github.shivamdevs.tuck.plist",
  ]
end
RUBY
echo "Casks/tuck.rb -> $version"
