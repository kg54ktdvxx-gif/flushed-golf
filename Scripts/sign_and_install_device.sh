#!/bin/zsh
# Sign an unsigned Debug build of FlushedGolf with the development profile and install it
# on an attached iPhone. Needed because command-line xcodebuild cannot see the Apple ID that
# Xcode is signed in with ("No Accounts"), so automatic signing fails outside the Xcode GUI.
#
# Usage:
#   Scripts/sign_and_install_device.sh <path/to/FlushedGolf.app> [device-udid]
#
# Build the unsigned app first. Phone builds are optimised (Release) since 22 Nov 2026, and the
# owner's builds show the coach's text before a golf coach has reviewed it (COACH_PREVIEW; decision
# C2, 7 Dec 2026): this script refuses an app built without it.
#   xcodebuild build -project FlushedGolfApp/FlushedGolf.xcodeproj -scheme FlushedGolf \
#     -configuration Release -destination 'id=<udid>' -derivedDataPath <dd> \
#     FLUSHED_COACH_PREVIEW=COACH_PREVIEW CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
#
# Environment overrides:
#   PROFILE   path to the .mobileprovision (in Scripts/local.env)
#   IDENTITY  codesign identity, by hash when two certificates share a name (in Scripts/local.env)
#   NO_LAUNCH set to 1 to install without launching
#   STORE_TEXT set to 1 to sign an app built without COACH_PREVIEW (the App Store's coach text) on purpose
#   NO_INSTALL set to 1 to sign only. Read the signed app's entitlements before anything goes on
#             the phone (codesign -d --entitlements - <app>): the app group decides where the
#             library lives, and a build without it lost the library on 19 Nov 2026. Then install
#             with: xcrun devicectl device install app --device <udid> <app>
set -euo pipefail
# This Mac's devices and signing come from Scripts/local.env (untracked), or the environment.
REPO_ROOT=$(cd "$(dirname "$0")" && git rev-parse --show-toplevel)
[[ -f "$REPO_ROOT/Scripts/local.env" ]] && source "$REPO_ROOT/Scripts/local.env"

APP=${1:?usage: $0 <FlushedGolf.app> [device-udid]}
UDID=${2:-${PHONE_UDID:?pass the phone UDID or set PHONE_UDID in Scripts/local.env}}
PROFILE=${PROFILE:?set PROFILE in Scripts/local.env}
IDENTITY=${IDENTITY:?set IDENTITY in Scripts/local.env}

[[ -d "$APP" ]] || { echo "not an app bundle: $APP" >&2; exit 1; }
# The owner's phone gets the owner's coach text, marked as a preview (Scripts/check_coach_preview.sh)
[[ "${STORE_TEXT:-0}" == 1 ]] || "$REPO_ROOT/Scripts/check_coach_preview.sh" owner "$APP"
[[ -f "$PROFILE" ]] || { echo "profile not found: $PROFILE (regenerate with asc profiles create, see Docs/CAPTURE_PROBE_CHECKLIST.md)" >&2; exit 1; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Entitlements come from the profile itself, so they can never disagree with it.
security cms -D -i "$PROFILE" > "$WORK/profile.plist"
plutil -extract Entitlements xml1 -o "$WORK/entitlements.plist" "$WORK/profile.plist"
EXPIRES=$(plutil -extract ExpirationDate raw "$WORK/profile.plist")
if ! plutil -extract ProvisionedDevices json -o - "$WORK/profile.plist" | grep -q "$UDID"; then
  echo "profile does not include device $UDID" >&2; exit 1
fi
echo "profile: $(plutil -extract Name raw "$WORK/profile.plist") (expires $EXPIRES)"

cp "$PROFILE" "$APP/embedded.mobileprovision"

# Nested code first (SwiftPM resource bundles, frameworks, extensions), then the app.
find "$APP" -mindepth 1 -depth \( -name '*.framework' -o -name '*.appex' -o -name '*.bundle' -o -name '*.dylib' \) -print0 \
  | while IFS= read -r -d '' nested; do
      codesign --force --sign "$IDENTITY" --timestamp=none "$nested"
    done
codesign --force --sign "$IDENTITY" --timestamp=none --entitlements "$WORK/entitlements.plist" "$APP"
codesign --verify --strict --deep "$APP"
echo "signed: $(codesign -dvv "$APP" 2>&1 | grep '^Authority=' | head -1)"

if [[ "${NO_INSTALL:-0}" == 1 ]]; then
  echo "signed only, not installed: $APP"
  exit 0
fi

xcrun devicectl device install app --device "$UDID" "$APP"
if [[ "${NO_LAUNCH:-0}" != 1 ]]; then
  BUNDLE_ID=$(plutil -extract CFBundleIdentifier raw "$APP/Info.plist")
  xcrun devicectl device process launch --device "$UDID" "$BUNDLE_ID"
fi
