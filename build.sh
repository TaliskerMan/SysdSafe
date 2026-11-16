#!/bin/bash
set -euo pipefail

export PATH="$PATH:/home/freecode/flutter/bin"

# Versioning: single source of truth from pubspec.yaml
VERSION=$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d'+' -f1)
if [[ -z "$VERSION" ]]; then
  echo "ERROR: could not read version from pubspec.yaml" >&2
  exit 1
fi

echo "Building SysdSafe version $VERSION for Linux..."

# Fix clang++ linker issue on some arm64/Linux environments
if [[ -d "/usr/lib/gcc/aarch64-linux-gnu/13" ]]; then
    export LIBRARY_PATH="/usr/lib/gcc/aarch64-linux-gnu/13:${LIBRARY_PATH:-}"
fi
if [[ -d "/usr/include/c++/13" ]]; then
    export CPLUS_INCLUDE_PATH="/usr/include/c++/13:/usr/include/aarch64-linux-gnu/c++/13:${CPLUS_INCLUDE_PATH:-}"
fi

ARCH=$(dpkg --print-architecture)

# Clean and Build Flutter App
flutter clean
flutter build linux --release

echo "Generating SBOM into Audit folder via Syft..."
mkdir -p Audit
flutter pub deps > Audit/sbom.txt

SYFT_BIN="syft"
if ! command -v syft &> /dev/null && [[ -f "${HOME}/.local/bin/syft" ]]; then
    SYFT_BIN="${HOME}/.local/bin/syft"
fi

SBOM_JSON_PATH="Audit/SBOM-Linux.json"
if command -v "${SYFT_BIN}" &> /dev/null; then
    "${SYFT_BIN}" dir:. \
        --exclude "./*.deb" \
        --exclude "./*.tar.gz" \
        --exclude "./artifacts" \
        --exclude "./deb_pkg" \
        --exclude "./Audit" \
        --exclude ./venv \
        --exclude ./android \
        --exclude ./ios \
        --exclude ./macos \
        --exclude ./build \
        --exclude ./packaging_output \
        --exclude ./dist \
        --exclude ./plan \
        --exclude ./.dart_tool \
        -o cyclonedx-json > "${SBOM_JSON_PATH}"
    # shellcheck disable=SC2016
    python3 -c '
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
if p.exists():
    raw = p.read_text(encoding="utf-8")
    cleaned = re.sub(r"/(?:Users|home)/[^/\"\\]+", "$HOME", raw)
    p.write_text(cleaned, encoding="utf-8")
' "${SBOM_JSON_PATH}"
    cp "${SBOM_JSON_PATH}" Audit/SBOM-Linux
    cp "${SBOM_JSON_PATH}" Audit/sbom.json
fi

echo "Running packaging script..."
./scripts/package_deb.sh

DEB_FILE="sysdsafe_${VERSION}_${ARCH}.deb"

echo "Generating Checksums..."
sha512sum "$DEB_FILE" > "${DEB_FILE}.sha512"
sha256sum "$DEB_FILE" > "${DEB_FILE}.sha256"

GPG_KEY="chuck@nordheim.online"
echo "Signing package with GPG key: $GPG_KEY..."
if command -v gpg > /dev/null 2>&1; then
    rm -f "${DEB_FILE}.asc" "${DEB_FILE}.sig" pubkey.asc chuck_pubkey.asc
    gpg --batch --no-tty --pinentry-mode loopback --local-user "$GPG_KEY" --detach-sign --armor "$DEB_FILE"
    gpg --batch --no-tty --pinentry-mode loopback --local-user "$GPG_KEY" --detach-sign --output "${DEB_FILE}.sig" "$DEB_FILE"
    gpg --batch --no-tty --export -a "$GPG_KEY" > "pubkey.asc"
    cp pubkey.asc chuck_pubkey.asc
else
    echo "WARNING: GPG not found - package NOT signed!" >&2
fi

# Copy to NOBuilds directory
echo "Copying to NOBuilds directory..."
DATE_STR=$(date +%m-%d-%Y)
NOBUILDS_DIR="${HOME}/NOBuilds/SysdSafe-${DATE_STR}-${VERSION}"
mkdir -p "${NOBUILDS_DIR}"

cp "${DEB_FILE}" "${NOBUILDS_DIR}/"
cp "${DEB_FILE}.asc" "${NOBUILDS_DIR}/" || true
cp "${DEB_FILE}.sig" "${NOBUILDS_DIR}/" || true
cp "${DEB_FILE}.sha512" "${NOBUILDS_DIR}/" || true
cp "${DEB_FILE}.sha256" "${NOBUILDS_DIR}/" || true
cp pubkey.asc "${NOBUILDS_DIR}/" || true
cp chuck_pubkey.asc "${NOBUILDS_DIR}/" || true
cp LICENSE "${NOBUILDS_DIR}/"
cp README.md "${NOBUILDS_DIR}/"
cp "${SBOM_JSON_PATH}" "${NOBUILDS_DIR}/" || true
cp Audit/SBOM-Linux "${NOBUILDS_DIR}/" || true
cp Audit/sbom.json "${NOBUILDS_DIR}/" || true
if [[ -f "Audit/security_report.md" ]]; then
    cp Audit/security_report.md "${NOBUILDS_DIR}/"
fi

# Generate source code archive
echo "Generating source tarball..."
tar --exclude=build --exclude=.dart_tool --exclude=.git --exclude=Audit --exclude="*.deb" -czf "${NOBUILDS_DIR}/sysdsafe_source.tar.gz" .

# Multi-file checksums in NOBuilds directory
(
    cd "${NOBUILDS_DIR}"
    sha512sum -- ./* > SHA512SUMS 2>/dev/null || true
    sha256sum -- ./* > SHA256SUMS 2>/dev/null || true
)

echo "Build and Release packaging complete for SysdSafe!"
