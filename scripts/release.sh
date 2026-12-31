#!/bin/sh
# Builds a release of Hindola for direct sale: a signed, notarised, stapled
# DMG plus a signed Sparkle appcast entry, in dist/.
#
# One-time setup (account holder):
#   - "Developer ID Application" certificate in the login keychain
#     (Xcode > Settings > Accounts > Manage Certificates > +).
#   - Notarisation credentials:
#       xcrun notarytool store-credentials hindola-notary --apple-id <id> --team-id 4QXWG8PZ6T
#   - Licence and update signing keys in the login keychain (already made:
#     `swift scripts/license.swift public` and Sparkle's `generate_keys --account hindola -p`).
#   - Real URLs in App/Updates.swift (Links) and HINDOLA_APPCAST_URL in project.yml.
#
# Usage: scripts/release.sh [--dry-run] [release-notes.html]
#   --dry-run builds, tests, packages and writes the appcast with the
#   development certificate, skipping the placeholder checks, Developer ID
#   export and notarisation. Proves the pipeline before the real thing.
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
DRY=0
[ "${1:-}" = "--dry-run" ] && { DRY=1; shift; }
NOTES=${1:-}

fail() { echo "release: $*" >&2; exit 1; }

# ---- Preflight: nothing placeholder may ship.
NOTARY_MODE=""
ASC_KEY_ID="${ASC_KEY_ID:-7954782MPU}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-02258ef5-a8d0-42f8-a7b6-758280237607}"
ASC_KEY="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
if [ $DRY = 0 ]; then
grep -q 'URL(string: "https://example.com' App/Updates.swift && fail "placeholder links in App/Updates.swift"
grep -q 'HINDOLA_APPCAST_URL: https://example.com' project.yml && fail "placeholder appcast URL in project.yml"
grep -qE 'example.com|DOWNLOAD_URL: ""' site/config.js && fail "download link not set in site/config.js"
security find-identity -v -p codesigning | grep -q "Developer ID Application" || fail "no Developer ID Application certificate"
if xcrun notarytool history --keychain-profile hindola-notary >/dev/null 2>&1; then
  NOTARY_MODE="profile"
elif [ -f "$ASC_KEY" ] && xcrun notarytool history --key "$ASC_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" >/dev/null 2>&1; then
  NOTARY_MODE="asc_key"
else
  fail "no working notarytool credentials (neither profile 'hindola-notary' nor ASC key $ASC_KEY)"
fi
echo "Notary auth: $NOTARY_MODE"
fi

VERSION=$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)
echo "Hindola $VERSION"

# ---- Tests: the model, the simulated Mac.
SWIFT_DETERMINISTIC_HASHING=1 swift test --package-path Packages/HindolaCore
swift run --package-path Packages/HindolaCore -c release hindola-sim --runs 1000 --steps 80 --seed 424242 --out build/release-sim
if ! grep -q "Failed: 0\." build/release-sim/summary.md; then
  [ $DRY = 1 ] && echo "release: WARNING simulation found failures (dry run continues)" || fail "simulation found failures: build/release-sim/summary.md"
fi

# ---- Build, archive, export with Developer ID.
xcodegen generate
rm -rf dist && mkdir -p dist
xcodebuild -project Hindola.xcodeproj -scheme Hindola -configuration Release -archivePath dist/Hindola.xcarchive archive
cat > dist/export.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>4QXWG8PZ6T</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST
if [ $DRY = 0 ]; then
  xcodebuild -exportArchive -archivePath dist/Hindola.xcarchive -exportOptionsPlist dist/export.plist -exportPath dist/export
else
  mkdir -p dist/export && ditto dist/Hindola.xcarchive/Products/Applications/Hindola.app dist/export/Hindola.app
fi
APP=dist/export/Hindola.app
codesign --verify --strict --deep "$APP"
[ $DRY = 0 ] && codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow && fail "debug entitlement in release build"
lipo -archs "$APP/Contents/MacOS/Hindola" | grep -q x86_64 || fail "not a universal binary"

# ---- DMG: the app, an Applications shortcut and the CLI.
STAGE=dist/dmg
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Hindola.app"
ln -s /Applications "$STAGE/Applications"
cp scripts/hindola "$STAGE/hindola (command-line tool)"
DMG="dist/Hindola-$VERSION.dmg"
hdiutil create -volname "Hindola $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
if [ $DRY = 0 ]; then
  codesign --sign "Developer ID Application" --timestamp "$DMG"
  # ---- Notarise and staple.
  if [ "$NOTARY_MODE" = "profile" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile hindola-notary --wait
  else
    xcrun notarytool submit "$DMG" --key "$ASC_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait
  fi
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl -a -t open --context context:primary-signature -v "$DMG"
fi

# ---- Checksum first so it is always recorded even if Sparkle signing is skipped.
shasum -a 256 "$DMG" | sed 's|dist/||' > "$DMG.sha256"

# ---- Sparkle: sign the update and write the appcast (private key from the keychain).
SPARKLE=$(find build/dd/SourcePackages/artifacts -path "*Sparkle/bin" -type d 2>/dev/null | head -1 || true)
[ -n "$SPARKLE" ] || SPARKLE=$(find build/fix-zoom2/dd-debug/SourcePackages/artifacts -path "*Sparkle/bin" -type d 2>/dev/null | head -1 || true)
[ -n "$SPARKLE" ] || SPARKLE=$(find ~/Library/Developer/Xcode/DerivedData -path "*artifacts/sparkle/Sparkle/bin" -type d 2>/dev/null | head -1 || true)
mkdir -p dist/updates
cp "$DMG" dist/updates/
[ -n "$NOTES" ] && cp "$NOTES" "dist/updates/Hindola-$VERSION.html"
if [ -n "$SPARKLE" ] && "$SPARKLE/generate_appcast" --account hindola dist/updates; then
  APPCAST_MSG="dist/updates/appcast.xml      upload with the DMG to the update feed location"
else
  echo "WARNING: Sparkle appcast skipped (restore 'Private key for signing Sparkle updates' account 'hindola' from 1Password to sign appcast.xml)" >&2
  APPCAST_MSG="(skipped - restore Sparkle private key for account 'hindola' from 1Password)"
fi
echo
echo "Ready:"
echo "  dist/Hindola-$VERSION.dmg      download for the website"
echo "  SHA-256 (publish next to the download): $(cut -d' ' -f1 "$DMG.sha256")"
echo "  $APPCAST_MSG"
