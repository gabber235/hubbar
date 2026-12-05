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
    # Fearlezz's osv-scanner check looks up Package.resolved's dependencies in osv.dev with it.
    pkgs.osv-scanner
    # The release signing identity comes from 1Password through them (secretspec.toml).
    pkgs.secretspec
    pkgs._1password-cli
    # Builds and tests the cross-platform Rust machine monitor in agent/.
    pkgs.cargo
    pkgs.rustc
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

    # Runs the Rust machine monitor agent unit tests.
    test-agent.exec = ''
      cargo test --manifest-path "${config.devenv.root}/agent/Cargo.toml" "$@"
    '';

    # Builds the release Rust machine monitor binary in agent/target/release/hubbar-node.
    build-agent.exec = ''
      cargo build --release --manifest-path "${config.devenv.root}/agent/Cargo.toml" "$@"
    '';

    # Runs the unit tests with coverage and writes it as lcov to the folder given (Fearlezz's
    # tests check reads it), leaving out the tests and the dependencies under .build.
    test-coverage.exec = ''
      set -euo pipefail
      out="$1"; shift
      swift test --quiet --enable-code-coverage "$@"
      bin="$(swift build --show-bin-path)"
      # One bundle per test target, each named after it.
      objects=()
      for bundle in "$bin"/*.xctest; do
        objects+=(-object "$bundle/Contents/MacOS/$(basename "$bundle" .xctest)")
      done
      xcrun llvm-cov export -format=lcov \
        -instr-profile "$bin/codecov/default.profdata" \
        -ignore-filename-regex '(/\.build/|/Tests/)' \
        "''${objects[@]}" > "$out/lcov.info"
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
      # Resources/Info.plist holds the version; release-please bumps it.
      cp Resources/Info.plist "$app/Contents/Info.plist"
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
      # With the release identity given (CI, from secretspec.toml), sign with it from a keychain
      # of its own; otherwise build-app signs with this machine's identity.
      if [ -n "''${HUBBAR_SIGNING_P12:-}" ]; then
        keychain="$(mktemp -d)/release.keychain-db"
        password="$(openssl rand -hex 16)"
        security create-keychain -p "$password" "$keychain"
        security set-keychain-settings "$keychain"
        security unlock-keychain -p "$password" "$keychain"
        # security import tells the format from the file's extension.
        p12="$(mktemp -d)/release.p12"
        printf '%s' "$HUBBAR_SIGNING_P12" | base64 --decode > "$p12"
        security import "$p12" -k "$keychain" -P "$HUBBAR_SIGNING_PASSWORD" -T /usr/bin/codesign
        rm -f "$p12"
        # Apple's intermediate that issues Apple Development certificates, so codesign trusts it.
        curl -fsSL https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer -o "$keychain.wwdr.cer"
        security import "$keychain.wwdr.cer" -k "$keychain" || true
        security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
        security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
        HUBBAR_SIGN_IDENTITY="$(security find-identity -v -p codesigning "$keychain" | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)"
        # A release must carry this identity: an expired or untrusted one would leave the app
        # signed ad hoc, which macOS treats as a new app on every update.
        if [ -z "$HUBBAR_SIGN_IDENTITY" ]; then
          security find-identity -p codesigning "$keychain" >&2
          echo "The release identity from secretspec.toml is not a valid Apple Development identity." >&2
          exit 1
        fi
        export HUBBAR_SIGN_IDENTITY
        trap 'security delete-keychain "$keychain"' EXIT
      fi
      app="$(build-app | tail -1)"
      version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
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
