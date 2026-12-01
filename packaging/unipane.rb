cask "unipane" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/busune-studio/unipane/releases/download/v#{version}/Unipane-#{version}.zip"
  name "Unipane"
  desc "Keeps a workday's few apps in one window and switches between them instantly"
  homepage "https://github.com/busune-studio/unipane"

  depends_on macos: :sequoia

  app "Unipane.app"

  # Unipane is signed ad-hoc, not with a Developer ID; without this Gatekeeper refuses the first launch.
  postflight_steps default_base: :appdir do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "Unipane.app"], chdir: ".",
        writable_paths: ["Unipane.app"]
  end

  uninstall quit: "studio.busune.hub"

  # The bundle identifier and data folder keep their original "hub" names.
  zap trash: [
    "~/Library/Application Support/Hub",
    "~/Library/Caches/studio.busune.hub",
    "~/Library/HTTPStorages/studio.busune.hub",
    "~/Library/Preferences/studio.busune.hub.plist",
    "~/Library/WebKit/studio.busune.hub",
  ]
end
