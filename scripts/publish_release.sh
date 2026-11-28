#!/bin/bash
set -euo pipefail

echo "=== SysdSafe Release Publisher ==="

# Define the GPG Key (CP-ChangeComments: standardized on chuck@nordheim.online per L-DEB-Packaging)
GPG_KEY="chuck@nordheim.online"

# Ensure we are in the correct directory (sysdsafe root)
if [[ ! -d "scripts" ]]; then
    echo "Error: Please run this script from the root of the sysdsafe repository." >&2
    echo "Usage: ./scripts/publish_release.sh" >&2
    exit 1
fi

# Extract the version from the .version file
if [[ ! -f "scripts/.version" ]]; then
    echo "Error: scripts/.version not found." >&2
    exit 1
fi

VERSION=$(cat scripts/.version)
DEB_FILE="sysdsafe_${VERSION}_amd64.deb"

if [[ ! -f "$DEB_FILE" ]]; then
    echo "Error: $DEB_FILE not found. Please run ./scripts/package_deb.sh first." >&2
    exit 1
fi

echo "1. Generating SHA512 Checksums..."
sha512sum "$DEB_FILE" > "${DEB_FILE}.sha512"

echo "2. Exporting Public GPG Key ($GPG_KEY)..."
gpg --armor --export "$GPG_KEY" > pubkey.asc

echo "3. Signing the DEB package..."
# Remove any existing signature to avoid conflict
rm -f "${DEB_FILE}.sig"
gpg -u "$GPG_KEY" --detach-sign --armor --output "${DEB_FILE}.sig" "$DEB_FILE"

echo "4. Creating GitHub Release and Uploading Assets..."
# Verify gh CLI is installed
if ! command -v gh &> /dev/null; then
    echo "Error: GitHub CLI (gh) is not installed or not in PATH." >&2
    echo "Please install it from https://cli.github.com/ and authenticate with 'gh auth login'" >&2
    exit 1
fi

# Check if it's a git repo
if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    echo "Error: This directory is not a git repository." >&2
    echo "Please initialize git, add your remote, commit, and push your changes before releasing." >&2
    exit 1
fi

gh release create "v$VERSION" \
    --title "SysdSafe v$VERSION" \
    --notes "Official Release of SysdSafe version $VERSION. See \`docs/USER_GUIDE.md\` for installation instructions and security disclosures." \
    "$DEB_FILE" \
    "${DEB_FILE}.sig" \
    "${DEB_FILE}.sha512" \
    pubkey.asc \
    docs/USER_GUIDE.md

echo "====================================================="
echo "Success! Release v$VERSION published successfully to GitHub."
echo "====================================================="
