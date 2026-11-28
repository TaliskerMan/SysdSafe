# SysdSafe v1.0.17 Official Linux Release

**SysdSafe** is a safety-first graphical auditing and hardening assistant for **systemd** services on Debian, Ubuntu, Pop!_OS, and derivatives — reading `systemd-analyze security`, translating missing protections into plain-language guidance, and applying reversible low-risk **Tier 1** hardening via isolated drop-in files (`/etc/systemd/system/<unit>.d/sysdsafe-tier1.conf`) while permanently shielding critical login, networking, printing, hardware, and container services under **"First, Do No Harm."**

## What's Changed Since v1.0.15 (`v1.0.16` – `v1.0.17`)
- **SonarQube Cloud & Snyk Full Remediation (`TaliskerMan_SysdSafe`):** Resolved all 54 SonarQube Cloud findings across `lib/**/*.dart`, `assets/audit_viewer.html` (WCAG AA contrast, `prefers-reduced-motion: reduce`, modern DOM APIs), `docs/guide/build_guide.js` (ES module `REPO_ROOT` path containment & linear-time $O(n)$ parsers), and packaging shell scripts — achieving **Quality Gate `OK` (`0` Bugs, `0` Vulnerabilities, `0` Code Smells)** and **`0` Snyk Code & Open Source issues**.
- **Log Sanitization & Rotation (`CP-Logging`):** Hardened `/var/lib/sysdsafe/app.log` in `LogService` with CR/LF log-injection sanitization, `0600` root-only permissions, and a 5 MiB automatic rotation cap.
- **Supply-Chain Hardening (`CVE-2026-27704`):** Enforced `flutter: ">=3.41.0"` SDK floor in `pubspec.yaml` and `flutter pub get --enforce-lockfile` in `build.sh`, achieving `0` Grype, OSV-Scanner, and Trivy vulnerabilities across `pubspec.lock` and `Audit/SBOM-Linux.json`.
- **Refreshed Documentation & Bundled PDF Manual (`v1.0.17`):** Regenerated the 14-page `SysdSafe_User_Guide.pdf` (`v1.0.17`) and included it alongside `.deb.sha512.asc` in the official release assets.

## Package Integrity & Verification

| Asset | Description |
|---|---|
| `sysdsafe_1.0.17_amd64.deb` | Debian/Ubuntu 64-bit (`amd64`) desktop package |
| `sysdsafe_1.0.17_amd64.deb.asc` | GPG ASCII-armored detached signature |
| `sysdsafe_1.0.17_amd64.deb.sig` | GPG binary detached signature |
| `sysdsafe_1.0.17_amd64.deb.sha512` | SHA-512 package checksum |
| `sysdsafe_1.0.17_amd64.deb.sha512.asc` | GPG detached signature on SHA-512 checksum |
| `sysdsafe_1.0.17_amd64.deb.sha256` | SHA-256 package checksum |
| `pubkey.asc` / `chuck_pubkey.asc` | Maintainer GPG public key (`Chuck Talk <chuck@nordheim.online>`) |
| `sysdsafe_source.tar.gz` | Corresponding AGPL-3.0 source archive |
| `SBOM-Linux.json` / `sbom.json` | CycloneDX Software Bill of Materials (SBOM) |
| `security_report.md` | Multi-scanner security and quality audit report |
| `SysdSafe_User_Guide.pdf` | Official User Guide & manual (`v1.0.17`) |
| `SHA512SUMS` / `SHA256SUMS` | Combined release asset checksum manifests |

### Verification & Installation

```bash
# Verify SHA-512 checksum
sha512sum -c sysdsafe_1.0.17_amd64.deb.sha512

# Import Chuck Talk's release signing key and verify GPG detached signature
gpg --import chuck_pubkey.asc
gpg --verify sysdsafe_1.0.17_amd64.deb.asc sysdsafe_1.0.17_amd64.deb

# Install
sudo apt install ./sysdsafe_1.0.17_amd64.deb
```
