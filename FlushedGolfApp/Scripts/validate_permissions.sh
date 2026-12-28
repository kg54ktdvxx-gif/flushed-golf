#!/bin/bash
# validate_permissions.sh
# Validates that Info.plist contains all required permission descriptions
# Run this as a build phase to catch missing permissions before runtime

set -e

# Find Info.plist - check multiple possible locations
if [ -n "$SRCROOT" ]; then
    # Running as Xcode build phase
    INFO_PLIST="${SRCROOT}/Info.plist"
else
    # Running manually - find relative to script location
    SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
    PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
    INFO_PLIST="${PROJECT_ROOT}/FlushedGolfApp/Info.plist"
fi

if [ ! -f "$INFO_PLIST" ]; then
    echo "❌ Error: Info.plist not found at: $INFO_PLIST"
    exit 1
fi

echo "📄 Checking: $INFO_PLIST"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo "🔍 Validating Info.plist permissions..."

# Required permissions for FlushedGolf: filming, its sound, importing from Photos and saving a shared
# video to Photos. Location left with the Range Finder (d1472fba); this list still asked for it until
# 6 Dec 2026, so the script failed on every run.
REQUIRED_PERMISSIONS=(
    "NSCameraUsageDescription"
    "NSMicrophoneUsageDescription"
    "NSPhotoLibraryUsageDescription"
    "NSPhotoLibraryAddUsageDescription"
)

MISSING_PERMISSIONS=()
VALID_PERMISSIONS=()

# Check each required permission
for permission in "${REQUIRED_PERMISSIONS[@]}"; do
    if /usr/libexec/PlistBuddy -c "Print :$permission" "$INFO_PLIST" &>/dev/null; then
        description=$(/usr/libexec/PlistBuddy -c "Print :$permission" "$INFO_PLIST")
        if [ -n "$description" ] && [ "$description" != "" ]; then
            echo -e "${GREEN}✅ $permission: $description${NC}"
            VALID_PERMISSIONS+=("$permission")
        else
            echo -e "${RED}❌ $permission: EMPTY DESCRIPTION${NC}"
            MISSING_PERMISSIONS+=("$permission (empty)")
        fi
    else
        echo -e "${RED}❌ $permission: MISSING${NC}"
        MISSING_PERMISSIONS+=("$permission")
    fi
done

echo ""
echo "📊 Summary:"
echo "  Valid: ${#VALID_PERMISSIONS[@]}/${#REQUIRED_PERMISSIONS[@]}"
echo "  Missing: ${#MISSING_PERMISSIONS[@]}"

if [ ${#MISSING_PERMISSIONS[@]} -gt 0 ]; then
    echo ""
    echo -e "${RED}❌ BUILD FAILED: Missing required permission descriptions${NC}"
    echo ""
    echo "Missing permissions:"
    for permission in "${MISSING_PERMISSIONS[@]}"; do
        echo "  - $permission"
    done
    echo ""
    echo "This prevents iOS from showing permission dialogs and will cause runtime failures."
    echo ""
    echo "Fix by adding to Info.plist:"
    echo "  <key>PermissionKey</key>"
    echo "  <string>Description of why app needs this permission</string>"
    echo ""
    exit 1
fi

echo -e "${GREEN}✅ All required permissions present${NC}"
exit 0
