class Bluepill < Formula
  desc "Headless zero-Electron macOS iMessage, SMS & RCS relay daemon + Cloud Relay + Web UI for BluePill"
  homepage "https://bluepill.app"
  url "https://github.com/nertwork/bluepill/archive/refs/tags/v1.2.19.tar.gz"
  sha256 "81186034e2c48595fe07179fefab57c3740c9743821c80ebc6d5cfb1d4ea4ca1"
  version "1.2.19"
  license "MIT"
  head "https://github.com/nertwork/bluepill.git", branch: "main"

  bottle do
    root_url "https://github.com/nertwork/bluepill/releases/download/v1.2.19"
    sha256 cellar: :any_skip_relocation, all: "10f6cb8346b9487b8e70a0ab6b532f3b1a1cc985fac0a817451f114ec425ea60"
  end

  def install
    bin.install "server/bluepill_server.py" => "bluepill-server"
    bin.install_symlink "bluepill-server" => "imsgd"
    if OS.mac? && File.exist?("server/macos/BluePillPhotoHelper.m")
      helper_app = libexec/"BluePillPhotoHelper.app"
      (helper_app/"Contents/MacOS").mkpath
      cp "server/macos/BluePillPhotoHelper-Info.plist", helper_app/"Contents/Info.plist"
      system "/usr/bin/clang",
             "-arch", "x86_64", "-arch", "arm64",
             "-mmacosx-version-min=13.0",
             "-fobjc-arc",
             "-Wall", "-Wextra", "-Werror",
             "-framework", "Foundation",
             "-framework", "Photos",
             "-framework", "ApplicationServices",
             "-framework", "CoreServices",
             "-Wl,-sectcreate,__TEXT,__info_plist,server/macos/BluePillPhotoHelper-Info.plist",
             "-o", helper_app/"Contents/MacOS/BluePillPhotoHelper",
             "server/macos/BluePillPhotoHelper.m"
      system "codesign", "-f", "-s", "-", "-i", "com.nertwork.bluepill.photo-helper", helper_app
    end
  end

  def post_install
    help_out = Utils.safe_popen_read(bin/"bluepill-server", "--help")
    if help_out.include?("preflight")
      system bin/"bluepill-server", "preflight", "--no-fix"
    else
      system bin/"bluepill-server", "--selftest"
    end
  rescue StandardError
    nil
  end

  def caveats
    <<~EOS
      BluePill Cloud Setup (Default — Zero Port-Forwarding):
        1. bluepill-server login
           (Opens https://bluepill.app/portal to link your Mac to BluePill Cloud)
        2. bluepill-server setup-permissions
           (Installs BluePillPhotoHelper.app from #{opt_libexec}/BluePillPhotoHelper.app into
            /Library/Application Support/BluePill/ or ~/Library/Application Support/BluePill/
            outside Homebrew's sandbox, and checks Full Disk Access, Photos access, and
            unified Notes/Calendar Automation)
        3. brew services start bluepill
        4. Grant any remaining macOS Permissions (System Settings -> Privacy & Security):
           - Full Disk Access: allow Terminal / Homebrew Python (reads chat.db, Notes, Calendar, Photos)
           - Photos: allow BluePillPhotoHelper.app Full Access (required for iCloud Photos deletion)
           - Automation: allow BluePillPhotoHelper.app to control Notes.app and Calendar.app (and Python / bluepill-server for Messages.app)
        5. Verify everything is green:
           bluepill-server doctor

      Cloud Managed Updates (BluePill Cloud Perk):
        When linked to BluePill Cloud, background stable update checks run
        automatically and require explicit confirmation in the UI or via:
          bluepill-server update-status
          bluepill-server update --confirm

      Local-Only / iCloud Hub Preflight:
        Verify Full Disk Access & macOS permissions:
          bluepill-server setup-permissions --check-only
          bluepill-server preflight
        Check Cloud Relay status at any time:
          bluepill-server relay-status

      All three iCloud Hub modules (Notes, Calendar, Photos) are enabled by default
      and configured in ~/.config/bluepill/server.json (relay config in ~/.config/bluepill/relay.json).
      Run local-only without Cloud Relay using: bluepill-server serve --no-relay
    EOS
  end

  service do
    run [opt_bin/"bluepill-server", "serve", "--port", "1235"]
    keep_alive true
    working_dir var
    log_path var/"log/bluepill-server.log"
    error_log_path var/"log/bluepill-server.err.log"
  end

  test do
    assert_match "bluepill-server 1.2.19", shell_output("#{bin}/bluepill-server --version")
    help_out = shell_output("#{bin}/bluepill-server --help")
    if help_out.include?("preflight")
      assert_match "\"status\":", shell_output("#{bin}/bluepill-server preflight --no-fix")
    else
      system bin/"bluepill-server", "--selftest"
    end
  end
end
