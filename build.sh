#!/usr/bin/env bash
# SysdSafe Linux Release Builder
# SPDX-License-Identifier: AGPL-3.0-or-later
# CP-ChangeComments (2026-11-27, v1.0.17): Added ~/.local/flutter lookup,
# lockfile enforcement, path-sanitized CycloneDX SBOM, artifacts/ staging,
# SysdSafe_User_Guide.pdf bundling, .deb.sha512.asc signature, and sorted checksums.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

export PATH="${HOME}/.local/flutter/bin:${HOME}/flutter/bin:${PATH}"

VERSION="$(grep '^version:' pubspec.yaml | awk '{print $2}' | cut -d'+' -f1)"
if [[ -z "${VERSION}" ]]; then
    echo "ERROR: could not read version from pubspec.yaml" >&2
    exit 1
fi
readonly PKG_NAME="sysdsafe"
readonly SBOM_JSON_PATH="Audit/SBOM-Linux.json"
readonly GPG_KEY="chuck@nordheim.online"
readonly ARTIFACTS="${SCRIPT_DIR}/artifacts"

echo "Building SysdSafe version ${VERSION} for Linux..."

if [[ -d "/usr/lib/gcc/aarch64-linux-gnu/13" ]]; then
    export LIBRARY_PATH="/usr/lib/gcc/aarch64-linux-gnu/13:${LIBRARY_PATH:-}"
fi
if [[ -d "/usr/include/c++/13" ]]; then
    export CPLUS_INCLUDE_PATH="/usr/include/c++/13:/usr/include/aarch64-linux-gnu/c++/13:${CPLUS_INCLUDE_PATH:-}"
fi

ARCH="$(dpkg --print-architecture)"

rm -rf "${ARTIFACTS}"
mkdir -p "${ARTIFACTS}"

flutter pub get --enforce-lockfile
flutter build linux --release

echo "Generating SBOM into Audit folder via Syft..."
mkdir -p Audit
flutter pub deps > Audit/sbom.txt

SYFT_BIN="syft"
if ! command -v syft &> /dev/null && [[ -f "${HOME}/.local/bin/syft" ]]; then
    SYFT_BIN="${HOME}/.local/bin/syft"
fi

if command -v "${SYFT_BIN}" &> /dev/null; then
    "${SYFT_BIN}" dir:. \
        --source-name "${PKG_NAME}" \
        --source-version "${VERSION}" \
        --exclude "./*.deb" \
        --exclude "./*.tar.gz" \
        --exclude "./artifacts" \
        --exclude "./deb_pkg" \
        --exclude "./Audit" \
        --exclude "./preso" \
        --exclude './**/node_modules' \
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
    sed -i "s|${SCRIPT_DIR}/\?||g" "${SBOM_JSON_PATH}"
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

DEB_BASENAME="${PKG_NAME}_${VERSION}_${ARCH}.deb"
mv "${DEB_BASENAME}" "${ARTIFACTS}/${DEB_BASENAME}"
DEB_FILE="${ARTIFACTS}/${DEB_BASENAME}"

echo "Generating Checksums..."
(
    cd "${ARTIFACTS}"
    sha512sum "${DEB_BASENAME}" > "${DEB_BASENAME}.sha512"
    sha256sum "${DEB_BASENAME}" > "${DEB_BASENAME}.sha256"
)

echo "Signing package with GPG key: ${GPG_KEY}..."
if command -v gpg > /dev/null 2>&1; then
    gpg --batch --no-tty --yes --pinentry-mode loopback --local-user "${GPG_KEY}" --detach-sign --armor --output "${DEB_FILE}.asc" "${DEB_FILE}"
    gpg --batch --no-tty --yes --pinentry-mode loopback --local-user "${GPG_KEY}" --detach-sign --output "${DEB_FILE}.sig" "${DEB_FILE}"
    gpg --batch --no-tty --yes --pinentry-mode loopback --local-user "${GPG_KEY}" --detach-sign --armor --output "${DEB_FILE}.sha512.asc" "${DEB_FILE}.sha512"
    gpg --batch --no-tty --yes --export -a "${GPG_KEY}" > pubkey.asc
    cp pubkey.asc chuck_pubkey.asc
    cp pubkey.asc "${ARTIFACTS}/pubkey.asc"
    cp chuck_pubkey.asc "${ARTIFACTS}/chuck_pubkey.asc"
else
    echo "WARNING: GPG not found - package NOT signed!" >&2
fi

# write_directory_checksums computes sorted basename SHA512SUMS and SHA256SUMS manifests inside target_dir.
write_directory_checksums() {
    local target_dir="$1"
    (
        cd "${target_dir}"
        rm -f -- SHA512SUMS SHA256SUMS
        find . -maxdepth 1 -type f ! -name 'SHA512SUMS' ! -name 'SHA256SUMS' -printf '%P\n' | LC_ALL=C sort | xargs sha512sum > SHA512SUMS
        find . -maxdepth 1 -type f ! -name 'SHA512SUMS' ! -name 'SHA256SUMS' -printf '%P\n' | LC_ALL=C sort | xargs sha256sum > SHA256SUMS
    )
}

echo "Generating source tarball..."
tar --exclude=build --exclude=.dart_tool --exclude=.git --exclude=Audit --exclude=artifacts --exclude=preso --exclude=.scannerwork --exclude=.sonarlint --exclude='**/node_modules' --exclude="*.deb" -czf "${ARTIFACTS}/sysdsafe_source.tar.gz" .

cp "${SBOM_JSON_PATH}" "${ARTIFACTS}/SBOM-Linux.json"
cp Audit/sbom.json "${ARTIFACTS}/sbom.json"
if [[ -f "Audit/security_report.md" ]]; then
    cp Audit/security_report.md "${ARTIFACTS}/"
fi
if [[ -f "docs/SysdSafe_User_Guide.pdf" ]]; then
    cp docs/SysdSafe_User_Guide.pdf "${ARTIFACTS}/"
fi

write_directory_checksums "${ARTIFACTS}"

echo "Copying to NOBuilds directory..."
DATE_STR="$(date +%m-%d-%Y)"
NOBUILDS_DIR="${HOME}/NOBuilds/SysdSafe-${DATE_STR}-${VERSION}"
mkdir -p "${NOBUILDS_DIR}"

cp -- "${ARTIFACTS}/"* "${NOBUILDS_DIR}/"
cp LICENSE "${NOBUILDS_DIR}/"
cp README.md "${NOBUILDS_DIR}/"
cp Audit/SBOM-Linux "${NOBUILDS_DIR}/"
write_directory_checksums "${NOBUILDS_DIR}"

echo "Build and Release packaging complete for SysdSafe (${NOBUILDS_DIR})!"
