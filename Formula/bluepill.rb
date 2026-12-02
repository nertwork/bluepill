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
      system "xcrun", "clang",
             "-arch", "x86_64", "-arch", "arm64",
             "-mmacosx-version-min=14.0",
             "-fobjc-arc",
             "-Wall", "-Wextra", "-Werror",
             "-framework", "Foundation",
             "-framework", "Photos",
             "-Wl,-sectcreate,__TEXT,__info_plist,server/macos/BluePillPhotoHelper-Info.plist",
             "-o", helper_app/"Contents/MacOS/BluePillPhotoHelper",
             "server/macos/BluePillPhotoHelper.m"
      system "codesign", "-f", "-s", "-", "-i", "com.nertwork.bluepill.photo-helper", helper_app
    end
  end

  def post_install
    if OS.mac?
      src_helper = libexec/"BluePillPhotoHelper.app"
      if src_helper.exist?
        sys_root = Pathname.new("/Library/Application Support")
        sys_dir = sys_root/"BluePill"
        user_dir = Pathname.new("#{Dir.home}/Library/Application Support/BluePill")
        dest_dir = if (sys_dir.exist? && sys_dir.writable?) || (!sys_dir.exist? && sys_root.writable?)
          sys_dir
        else
          user_dir
        end
        begin
          dest_dir.mkpath
          dest_app = dest_dir/"BluePillPhotoHelper.app"
          rm_rf dest_app if dest_app.exist?
          cp_r src_helper, dest_app
          helper_bin = dest_app/"Contents/MacOS/BluePillPhotoHelper"
          chmod 0755, helper_bin if helper_bin.exist?
          system "xattr", "-dr", "com.apple.quarantine", dest_app.to_s if which("xattr")
        rescue StandardError => e
          opoo "Could not install BluePillPhotoHelper.app to #{dest_dir}: #{e.message}"
        end
      end
    end

    help_out = Utils.safe_popen_read(bin/"bluepill-server", "--help")
    if help_out.include?("setup-permissions")
      Kernel.system((bin/"bluepill-server").to_s, "setup-permissions", "--check-only")
    elsif help_out.include?("preflight")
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
           (Checks Full Disk Access, BluePillPhotoHelper.app Photos access, and Notes/Calendar Automation)
        3. brew services start bluepill
        4. Grant any remaining macOS Permissions (System Settings -> Privacy & Security):
           - Full Disk Access: allow Terminal / Homebrew Python (reads chat.db, Notes, Calendar, Photos)
           - Automation: allow Python / bluepill-server to control Messages.app, Notes.app, and Calendar.app
           - Photos: allow BluePillPhotoHelper.app Full Access (required for iCloud Photos deletion)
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
