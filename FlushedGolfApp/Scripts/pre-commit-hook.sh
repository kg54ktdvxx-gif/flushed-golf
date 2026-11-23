#!/bin/bash
# pre-commit-hook.sh
# Git pre-commit hook to run tests before allowing commit
# Install: ln -s ../../Scripts/pre-commit-hook.sh .git/hooks/pre-commit

set -e

echo "🧪 Running pre-commit checks..."
echo ""

# 1. Validate Info.plist permissions
echo "1️⃣  Validating Info.plist permissions..."
./Scripts/validate_permissions.sh
if [ $? -ne 0 ]; then
    echo ""
    echo "❌ Pre-commit failed: Info.plist validation failed"
    exit 1
fi
echo ""

# 2. Run unit tests (fast subset)
echo "2️⃣  Running unit tests..."
echo "   (This may take 30-60 seconds...)"

# Build and test
xcodebuild test \
    -scheme FlushedGolf \
    -destination 'platform=iOS Simulator,name=iPhone 15 Pro' \
    -only-testing:FlushedGolfTests \
    -quiet \
    2>&1 | grep -E "^(Test|.*FAILED)" || true

TEST_RESULT=${PIPESTATUS[0]}

if [ $TEST_RESULT -ne 0 ]; then
    echo ""
    echo "❌ Pre-commit failed: Unit tests failed"
    echo ""
    echo "Run tests manually to see failures:"
    echo "  xcodebuild test -scheme FlushedGolf -destination 'platform=iOS Simulator,name=iPhone 15 Pro'"
    echo ""
    echo "Or skip this hook with:"
    echo "  git commit --no-verify"
    echo ""
    exit 1
fi

echo ""
echo "✅ All pre-commit checks passed!"
echo ""
exit 0
