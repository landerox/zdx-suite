# Security Policy

## Supported versions

| Version | Supported |
| --- | --- |
| 0.1.x | Yes |

Security fixes land on `main` and ship in the next `0.1.x` release.

## Reporting a vulnerability

If you find a security-relevant issue (anything that could leak secrets,
allow shell injection, or escalate privileges), **please do not file a
public issue**.

Use GitHub's private **Report a vulnerability** form on the repository's
Security tab. If that form is unavailable, open a public issue that only asks
for a private contact channel, without any details of the problem.
Include:

- A clear description of the issue
- Steps to reproduce or a minimal proof-of-concept
- Any suggested mitigation

You can expect:

- Acknowledgement within 7 days
- A public fix released as soon as feasible (typical: 14–30 days)
- Credit in the security advisory if you'd like (opt-in)

## Scope reminders

This repo loads `.zsh` files into your interactive shell. Treat every
contribution that touches `eval`, `source <variable>`, command
substitution on untrusted input, credential files, or temp file handling
as security-sensitive.

Secret scanning is enforced by [`gitleaks`](https://github.com/gitleaks/gitleaks)
as a pre-commit hook; do not bypass it. GitHub secret scanning with push
protection also blocks pushes that contain recognized secrets.

## Verifying release artifacts

Each release is published by the `release.yml` workflow when a release tag,
such as `0.1.0`, is pushed. It ships two assets: `zdx-X.Y.Z.tar.gz`, a `git archive` of the
tagged commit, and `zdx-X.Y.Z.tar.gz.sha256`, its SHA-256 checksum. The
tarball also carries a Sigstore-backed build provenance attestation.
Release tags are not protected against being moved or deleted, so rely on the
attestation, which binds the tarball to the commit and workflow that built it.

Use a trusted checkout with the expected signed tag and the maintainer's
trusted signing key. Replace `X.Y.Z` with the release version and stop if any
check fails. Download the files into an empty directory.

```sh
# Confirm the signed tag and record its commit in the trusted checkout
git verify-tag X.Y.Z
commit=$(git rev-parse --verify 'refs/tags/X.Y.Z^{commit}')

# Download only the two expected files into a new directory
destination=$(mktemp -d)
cd "$destination"
gh release download X.Y.Z --repo landerox/zdx-suite \
  --pattern zdx-X.Y.Z.tar.gz --pattern zdx-X.Y.Z.tar.gz.sha256

# Verify the workflow, tag and commit that produced this archive
gh attestation verify zdx-X.Y.Z.tar.gz --repo landerox/zdx-suite \
  --signer-workflow landerox/zdx-suite/.github/workflows/release.yml \
  --source-ref refs/tags/X.Y.Z --source-digest "$commit"

# Check the SHA-256 published alongside the tarball (Linux)
sha256sum zdx-X.Y.Z.tar.gz | cmp - zdx-X.Y.Z.tar.gz.sha256

# The same check on macOS
shasum -a 256 zdx-X.Y.Z.tar.gz | cmp - zdx-X.Y.Z.tar.gz.sha256
```

For broader threat-model context, see
[`docs/security-assessment.md`](../docs/security-assessment.md).
