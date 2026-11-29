{ pkgs, lib, config, inputs, ... }:

{
  packages = [
    # Runs the checks fearlezz.toml lists, on this machine and in CI, and reports only what fails.
    inputs.fearlezz.packages.${pkgs.stdenv.system}.default
    # Fearlezz's safety check scans each change with it, so the management key never lands here.
    pkgs.gitleaks
    # Fearlezz reads the stills and films with it to compare them with the base.
    pkgs.ffmpeg
    # Fearlezz's actions check audits the GitHub workflows with it.
    pkgs.zizmor
  ];

  # Xcode builds everything: its SDK, compiler and linker. Nix's default stdenv would win on
  # PATH and in CC, LD and NIX_LDFLAGS, and Swift's link step fails with them.
  apple.sdk = null;
  stdenv = pkgs.stdenvNoCC;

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

    # Builds the app and zips it into dist/Hubbar-<version>.zip, the file a GitHub release
    # carries. ditto keeps the bundle's signature and symlinks, which plain zip can break.
    package-app.exec = ''
      set -euo pipefail
      cd "${config.devenv.root}"
      app="$(build-app | tail -1)"
      version="''${HUBBAR_VERSION:-0.0.0-dev}"
      mkdir -p dist
      zip="dist/Hubbar-$version.zip"
      rm -f "$zip"
      ditto -c -k --keepParent "$app" "$zip"
      echo "$zip"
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
