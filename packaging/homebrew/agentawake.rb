cask "agentawake" do
  version "1.0.0"
  sha256 "3d903c8bc1c42aa9439b5cdbc001770a1744ad36b34fbaba04ba5185a4dc19f3"

  url "https://github.com/seneralkan/agent-awake/releases/download/v#{version}/AgentAwake-#{version}.zip"
  name "AgentAwake"
  desc "Shows AI coding agents in the notch and keeps the computer awake while they work"
  homepage "https://github.com/seneralkan/agent-awake"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "AgentAwake.app"

  uninstall early_script: {
              executable: "#{appdir}/AgentAwake.app/Contents/MacOS/AgentAwake",
              args:       ["--uninstall-hooks"],
            },
            quit:         "com.jarvis.AgentAwake",
            # Through the app's own sudoers rule, which allows exactly this command without a password. Homebrew's
            # `sudo: true` runs `sudo -E`, and that rule refuses -E ("not allowed to preserve the environment").
            script:       {
              executable:   "/usr/bin/sudo",
              args:         ["-n", "/usr/bin/pmset", "-a", "disablesleep", "0"],
              must_succeed: false,
            },
            delete:       "/etc/sudoers.d/agentawake"

  zap trash: [
    "~/Library/Application Support/AgentAwake",
    "~/Library/Preferences/com.jarvis.AgentAwake.plist",
  ]

  caveats <<~EOS
    AgentAwake is not notarized yet, so macOS blocks the first launch.
    Allow it once with either:
      System Settings → Privacy & Security → Open Anyway
    or:
      xattr -dr com.apple.quarantine #{appdir}/AgentAwake.app

    Then click the moon in the menu bar and finish the two setup steps.
  EOS
end
