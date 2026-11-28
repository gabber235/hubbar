{ pkgs, lib, config, ... }:

{
  packages = [
    # Scans staged changes for leaked secrets (the management key must never land here).
    pkgs.gitleaks
  ];

  # Xcode builds everything: its SDK, compiler and linker. Nix's default stdenv would win on
  # PATH and in CC, LD and NIX_LDFLAGS, and Swift's link step fails with them.
  apple.sdk = null;
  stdenv = pkgs.stdenvNoCC;

  git-hooks.hooks.gitleaks = {
    enable = true;
    name = "gitleaks";
    # prek hands a multi word entry to gitleaks as separate positional arguments, which its
    # subcommand parser rejects, so the scan runs from a one word script.
    entry = toString (pkgs.writeShellScript "gitleaks-staged" ''
      exec ${pkgs.gitleaks}/bin/gitleaks git --pre-commit --staged --redact --no-banner
    '');
    pass_filenames = false;
  };

  scripts = {
    # Runs the unit tests, printing only failures and the summary.
    test.exec = ''
      swift test --quiet "$@"
    '';

    # Builds build/Hubbar.app, signed with the Apple Development identity when one is present.
    build-app.exec = ''
      set -euo pipefail
      cd "${config.devenv.root}"
      swift build -c release --product Hubbar
      bin="$(swift build -c release --show-bin-path)"
      app="build/Hubbar.app"
      rm -rf "$app"
      mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
      cp "$bin/Hubbar" "$app/Contents/MacOS/Hubbar"
      version="''${HUBBAR_VERSION:-0.0.0-dev}"
      sed "s/__VERSION__/$version/g" Resources/Info.plist > "$app/Contents/Info.plist"
      identity="''${HUBBAR_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
      if [ -n "$identity" ]; then
        codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
      else
        echo "No Apple Development identity found; signing ad hoc." >&2
        codesign --force --sign - "$app"
      fi
      echo "$app"
    '';

    # Builds the app and opens it, replacing a running copy.
    run-app.exec = ''
      set -euo pipefail
      app="$(build-app | tail -1)"
      pkill -x Hubbar || true
      open "${config.devenv.root}/$app"
    '';
  };
}
