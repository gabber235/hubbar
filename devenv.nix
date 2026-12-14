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
    # Runs the unit tests, printing only failures and the summary.
    test.exec = ''
      swift test --quiet "$@"
    '';

    # Runs structural ast-grep rules over Swift sources inside devenv shell (Fearlezz 0.7.0 runs
    # built-in [rule.*] outside devenv shell, where pkgs.ast-grep is not on PATH in CI).
    swift-rules.exec = ''
      set -euo pipefail
      out="$1"
      root="${config.devenv.root}"
      mkdir -p "$out"
      python3 - "$out/findings.jsonl" "$root" <<'PY'
      import json, os, subprocess, sys, tempfile

      out_path, root = sys.argv[1], os.path.realpath(sys.argv[2])

      RULES = [
          {
              "id": "no-labeled-segmented-picker",
              "level": "gate",
              "paths": ["Sources/HubbarUI"],
              "message": "A segmented Picker with a visible label squishes its label vertically inside narrow inspectors.",
              "fix": "Put the label in a VStack above the Picker and add .labelsHidden() before .pickerStyle(.segmented).",
              "yaml": """id: no-labeled-segmented-picker
      language: swift
      rule:
        pattern: 'Picker($TITLE, selection: $SEL) { $$$BODY }.pickerStyle(.segmented)'
      """,
              "bad": 'Picker("Mode", selection: $mode) { Text("A") }.pickerStyle(.segmented)',
              "good": 'Picker("Mode", selection: $mode) { Text("A") }.labelsHidden().pickerStyle(.segmented)',
          },
          {
              "id": "no-force-try",
              "level": "gate",
              "paths": ["Sources"],
              "message": "Force-trying crashes the app on runtime errors.",
              "fix": "Handle the error with do/catch, try?, or propagate it.",
              "yaml": """id: no-force-try
      language: swift
      rule:
        pattern: 'try! $EXPR'
      """,
              "bad": "let data = try! encoder.encode(value)",
              "good": "let data = try encoder.encode(value)",
          },
          {
              "id": "no-debug-print",
              "level": "flag",
              "paths": ["Sources/HubbarCore", "Sources/HubbarUI"],
              "message": "Debug print call left in library or UI code.",
              "fix": "Remove the print call or surface structured status/errors through the model.",
              "yaml": """id: no-debug-print
      language: swift
      rule:
        any:
          - pattern: 'print($$$ARGS)'
          - pattern: 'debugPrint($$$ARGS)'
      """,
              "bad": 'print("debug", value)',
              "good": 'logger.debug("state updated")',
          },
          {
              "id": "no-local-studio-drag",
              "level": "gate",
              "paths": ["Sources/HubbarUI/Studio"],
              "message": "DragGesture without coordinateSpace inside Studio scales deltas by canvas zoom and causes runaway drag speed.",
              "fix": "Pass an explicit unscaled coordinateSpace (such as .named(Self.viewportSpace) or .named(space)).",
              "yaml": """id: no-local-studio-drag
      language: swift
      rule:
        any:
          - pattern: 'DragGesture()'
          - pattern: 'DragGesture(minimumDistance: $D)'
      """,
              "bad": "DragGesture(minimumDistance: 5)",
              "good": "DragGesture(minimumDistance: 5, coordinateSpace: .named(space))",
          },
      ]

      def run_scan(yaml_text, paths):
          proc = subprocess.run(
              ["ast-grep", "scan", "--inline-rules", yaml_text, "--json=stream"] + paths,
              text=True,
              capture_output=True,
              cwd=root,
          )
          if proc.returncode not in (0, 1):
              sys.stderr.write(proc.stderr or f"ast-grep failed with exit {proc.returncode}\n")
              sys.exit(proc.returncode)
          matches = []
          for line in proc.stdout.splitlines():
              line = line.strip()
              if line:
                  matches.append(json.loads(line))
          return matches

      findings = []
      with tempfile.TemporaryDirectory() as tmp:
          for rule in RULES:
              # Self-test each rule against its bad and good snippets first.
              bad_file = os.path.join(tmp, f"{rule['id']}_bad.swift")
              good_file = os.path.join(tmp, f"{rule['id']}_good.swift")
              with open(bad_file, "w", encoding="utf-8") as fh:
                  fh.write(rule["bad"] + "\n")
              with open(good_file, "w", encoding="utf-8") as fh:
                  fh.write(rule["good"] + "\n")

              if not run_scan(rule["yaml"], [bad_file]):
                  sys.stderr.write(f"rule {rule['id']} self-test failed: bad snippet did not match\n")
                  sys.exit(1)
              if run_scan(rule["yaml"], [good_file]):
                  sys.stderr.write(f"rule {rule['id']} self-test failed: good snippet matched unexpectedly\n")
                  sys.exit(1)

              existing = [p for p in rule["paths"] if os.path.exists(os.path.join(root, p))]
              if not existing:
                  continue
              for hit in run_scan(rule["yaml"], existing):
                  file_path = hit.get("file", "")
                  if os.path.isabs(file_path):
                      real = os.path.realpath(file_path)
                      file_path = real[len(root) + 1:] if real.startswith(root + os.sep) else file_path
                  line_no = hit.get("range", {}).get("start", {}).get("line", 0) + 1
                  findings.append({
                      "file": file_path,
                      "line": line_no,
                      "level": rule["level"],
                      "rule": rule["id"],
                      "message": rule["message"],
                      "fix": rule["fix"],
                  })

      with open(out_path, "w", encoding="utf-8") as fh:
          for item in findings:
              fh.write(json.dumps(item) + "\n")
      PY
    '';

    # Builds all Swift products and tests and emits every compiler warning in Sources/ or Tests/
    # as Fearlezz JSONL findings so warnings on changed lines block at the working stage.
    swift-warnings.exec = ''
      set -euo pipefail
      out="$1"
      root="${config.devenv.root}"
      log="$out/swift-build.log"
      mkdir -p "$out"
      set +e
      swift build --build-tests > "$log" 2>&1
      status=$?
      set -e
      python3 - "$log" "$out/findings.jsonl" "$root" <<'PY'
      import json, os, re, sys

      log_path, out_path, root = sys.argv[1], sys.argv[2], os.path.realpath(sys.argv[3])
      ansi = re.compile(r"\x1b\[[0-9;]*m")
      pattern = re.compile(r"^(.+?):(\d+):(\d+): (warning|error): (.+)$")
      seen = set()
      findings = []
      with open(log_path, "r", encoding="utf-8", errors="replace") as fh:
          for raw in fh:
              clean = ansi.sub("", raw).rstrip("\n")
              m = pattern.match(clean)
              if not m:
                  continue
              file_path, line_s, _col, kind, msg = m.groups()
              real = os.path.realpath(file_path) if os.path.exists(file_path) else file_path
              if real.startswith(root + os.sep):
                  rel = real[len(root) + 1:]
              elif file_path.startswith("Sources/") or file_path.startswith("Tests/"):
                  rel = file_path
              else:
                  continue
              if not (rel.startswith("Sources/") or rel.startswith("Tests/")):
                  continue
              key = (rel, int(line_s), kind, msg)
              if key in seen:
                  continue
              seen.add(key)
              findings.append({
                  "file": rel,
                  "line": int(line_s),
                  "level": "gate",
                  "rule": "swift-" + kind,
                  "message": msg,
                  "fix": "Resolve the Swift compiler " + kind + " so the build stays warning-free.",
              })
      with open(out_path, "w", encoding="utf-8") as out:
          for item in findings:
              out.write(json.dumps(item) + "\n")
      PY
      if [ "$status" -ne 0 ]; then
        cat "$log" >&2
      fi
      exit "$status"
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
