{ pkgs, config, ... }:

let
  # Fearlezz as its release ships it. Its flake would compile it, about four minutes in every CI
  # leg. Move the version here, its hashes and .github/workflows/proof.yml together.
  fearlezz = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "fearlezz";
    version = "0.7.0";
    arch = pkgs.stdenv.hostPlatform.parsed.cpu.name;
    src = pkgs.fetchurl {
      url = "https://github.com/fearlezz-dev/fearlezz/releases/download/v${version}/fearlezz-${arch}-apple-darwin.tar.gz";
      sha256 = {
        aarch64 = "f3a66020ca7a7c0357b7af11eefa2d7400dd6665140a1e6ac5206758a33b33a4";
        x86_64 = "5b891499aeaab799da0d6de4549a2604a78cd0d672d1ab4eb8547736280b76ff";
      }.${arch};
    };
    sourceRoot = ".";
    dontFixup = true;
    installPhase = "install -D $(find . -type f -name fearlezz) $out/bin/fearlezz";
  };
in
{
  packages = [
    # Runs the checks fearlezz.toml lists, on this machine and in CI, and reports only what fails.
    fearlezz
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
    # Builds, formats, lints, and tests the cross-platform Rust machine monitor in agent/.
    pkgs.cargo
    pkgs.rustc
    pkgs.clippy
    pkgs.rustfmt
    # Structural AST rules run by the swift-rules Fearlezz check.
    pkgs.ast-grep
  ];

  # Xcode builds everything: its SDK, compiler and linker. Nix's default stdenv would win on
  # PATH and in CC, LD and NIX_LDFLAGS, and Swift's link step fails with them.
  apple.sdk = null;
  stdenv = pkgs.stdenvNoCC;

  scripts = {
    # Runs every unit and interaction test, printing only failures and the summary. Give it
    # `--filter <suite or test>` for one of them.
    test.exec = ''
      swift test --quiet "$@"
    '';

    # Draws the named stills, or all of them, into build/look and prints where.
    still.exec = ''
      cd "${config.devenv.root}"
      swift run -q HubbarLook build/look/stills "$@"
      echo "build/look/stills"
    '';

    # Plays the named plays, or all of them, with real events in a window behind every other one.
    play.exec = ''
      swift run -q HubbarLook play "$@"
    '';

    # The same, filmed into build/look/films.
    film.exec = ''
      cd "${config.devenv.root}"
      swift run -q HubbarLook studio build/look/films "$@"
    '';

    # Runs the structural Swift rules (sgconfig.yml), each tried on its own test first, and writes
    # what they find to the folder given. Not Fearlezz's own [rule.*]: those run outside this
    # shell, where CI has no ast-grep.
    swift-rules.exec = ''
      set -euo pipefail
      out="$1"
      cd "${config.devenv.root}"
      mkdir -p "$out"
      ast-grep test --skip-snapshot-tests > "$out/rule-tests.log" || { cat "$out/rule-tests.log" >&2; exit 1; }
      # A found error makes the scan exit 1; what it found is read below.
      ast-grep scan --json=stream > "$out/scan.jsonl" || [ $? -eq 1 ]
      python3 scripts/findings.py ast-grep < "$out/scan.jsonl" > "$out/findings.jsonl"
    '';

    # Builds everything and writes every compiler warning in Sources/ and Tests/ to the folder
    # given. A build says nothing about files it has no need to compile again, so each is touched
    # first: a warning an earlier build already printed would otherwise be missed.
    swift-warnings.exec = ''
      set -euo pipefail
      out="$1"
      cd "${config.devenv.root}"
      mkdir -p "$out"
      find Sources Tests -name '*.swift' -exec touch {} +
      status=0
      swift build --build-tests > "$out/swift-build.log" 2>&1 || status=$?
      python3 scripts/findings.py swift-build . < "$out/swift-build.log" > "$out/findings.jsonl"
      [ "$status" -eq 0 ] || cat "$out/swift-build.log" >&2
      exit "$status"
    '';

    # Tests the scripts in scripts/.
    test-scripts.exec = ''
      cd "${config.devenv.root}/scripts"
      python3 -m unittest --quiet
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
    # tests check reads it), leaving out the tests and the dependencies under .build. Tests that
    # hang fail after 15 minutes (they take two) with the names of those still running and what
    # their process was doing. Not --quiet, which leaves out which tests started.
    test-coverage.exec = ''
      set -euo pipefail
      out="$1"; shift
      python3 "${config.devenv.root}/scripts/deadline.py" 900 swift test --enable-code-coverage "$@"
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
      swift build -c release --product hubbarctl
      bin="$(swift build -c release --show-bin-path)"
      app="build/Hubbar.app"
      rm -rf "$app"
      mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
      cp "$bin/Hubbar" "$app/Contents/MacOS/Hubbar"
      cp "$bin/hubbarctl" "$app/Contents/Helpers/hubbarctl"
      # Resources/Info.plist holds the version; release-please bumps it.
      cp Resources/Info.plist "$app/Contents/Info.plist"
      # Compile the canonical full bleed PNG master into Assets.car and fallback AppIcon.icns.
      icon_tmp="$(mktemp -d)"
      trap 'rm -rf "$icon_tmp"' EXIT
      mkdir -p "$icon_tmp/Assets.xcassets/AppIcon.appiconset"
      printf '%s\n' '{"info":{"author":"xcode","version":1}}' > "$icon_tmp/Assets.xcassets/Contents.json"
      cp Resources/icon.png "$icon_tmp/Assets.xcassets/AppIcon.appiconset/icon.png"
      printf '%s\n' '{"images":[{"filename":"icon.png","idiom":"mac","scale":"2x","size":"512x512"}],"info":{"author":"xcode","version":1}}' > "$icon_tmp/Assets.xcassets/AppIcon.appiconset/Contents.json"
      if ! icon_log="$(xcrun actool "$icon_tmp/Assets.xcassets" \
        --compile "$app/Contents/Resources" \
        --app-icon AppIcon \
        --output-partial-info-plist "$icon_tmp/icon.plist" \
        --platform macosx \
        --minimum-deployment-target 26.0 \
        --target-device mac 2>&1)"; then
        printf '%s\n' "$icon_log" >&2
        exit 1
      fi
      identity="''${HUBBAR_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
      if [ -n "$identity" ]; then
        # What is inside is signed first, as the app's signature covers it.
        codesign --force --options runtime --timestamp=none --sign "$identity" "$app/Contents/Helpers/hubbarctl"
        codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
      else
        echo "No Apple Development identity found; signing ad hoc." >&2
        codesign --force --sign - "$app/Contents/Helpers/hubbarctl"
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
