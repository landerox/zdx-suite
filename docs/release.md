# Publishing ZDX

The product version lives in `pyproject.toml`, `uv.lock`, `functions/zdx-version.zsh` and the changelog. Version tags have the form `X.Y.Z`.

## Initial publication

### Verify the destination

Obtain the owner's approval for publication. Confirm the GitHub account and the repository's numeric ID, owner, public visibility and default branch. Record the ID. A repository recreated under the same name has a different identity. Check its settings again before pushing.

```sh
gh api repos/landerox/zdx-suite --jq '{id, owner: .owner.login, visibility, default_branch}'
git ls-remote https://github.com/landerox/zdx-suite.git
```

The remote must be empty, and `git ls-remote` must succeed. Stop if it fails or lists any refs. Use a fresh directory containing only the reviewed source. Keep previous Git metadata, local settings, backups, virtual environments, secrets and validation caches out of the release. Preserve any earlier checkout and its local tags privately.

### Prepare the signed root

1. Run `git init -b main` in the clean directory. Configure the owner's signing identity. Follow the [contributor setup](../.github/CONTRIBUTING.md#local-setup) and install the hooks.
2. Stage the approved source. Inspect `git diff --cached --stat`, `git diff --cached --check` and `git status --short`.
3. Run `just surfaces --strict` and `just agent-check`. Review and restage any formatter changes and repeat both checks. The approved index and working files must match.
4. Create the root with `git commit -s -S -m 'feat(repo): initialize zdx suite'`. Check `git verify-commit HEAD`, the author, committer and sign-off in `git show -s --format=fuller` and the single commit reported by `git rev-list --count HEAD`.
5. Run `uv run --locked pre-commit run --hook-stage manual --all-files` on that commit. These CI checks cover secrets, file size and conflict markers.

### Configure GitHub and publish

- Enable Actions with a read-only default token and approval for external contributors. Require full commit SHAs. Allow GitHub-owned actions and the three third-party actions used here, `astral-sh/setup-uv@*`, `lycheeverse/lychee-action@*` and `ossf/scorecard-action@*`.
- Use the checked-in [CodeQL workflow](../.github/workflows/codeql.yml) with default setup disabled. Enable secret scanning, push protection and private vulnerability reporting.
- Allow squash and rebase, delete merged branches automatically and require web-commit sign-off. Use PR titles for squash subjects and the original commit messages for the body. Check the DCO trailers before merging.
- Add `origin` with `git remote add origin https://github.com/landerox/zdx-suite.git`. Recheck the ID, both remote URLs and the empty refs immediately before `git push --no-follow-tags origin HEAD:refs/heads/main`.
- Compare `git rev-parse HEAD` with remote `main`. Confirm GitHub reports the same SHA and a verified signature with `gh api repos/landerox/zdx-suite/commits/main --jq '{sha, verified: .commit.verification.verified}'`.
- Apply the [main ruleset](../.github/rulesets/main.json) as soon as the root exists. Verify the effective rules for `main`. They require a PR, verified signatures, linear history, resolved conversations, current checks and CodeQL scanning. They block force pushes and deletion and grant no bypasses.

### Check each job before tagging

Run `gh run list --commit "$(git rev-parse HEAD)"` and inspect the jobs for that exact revision.

| Event | Expected checks |
| --- | --- |
| Push to public `main` | Quality Gates (`lint`), macOS (`bats (macOS)`), `CodeQL` and OpenSSF Scorecard (`Analyze`) |
| Pull request to `main` | `lint`, `bats (macOS)`, `CodeQL` and `DCO` |
| Signed version tag | `Attest and release` |

Scorecard publishes its results externally. DCO runs only on pull requests. The [testing standard](testing.md#continuous-integration) describes the scheduled and manual maintenance jobs.

Wait for every push job to succeed before tagging. If a check fails after publication, fix it through a pull request and verify the corrected commit on `main`. Confirm the ruleset is active, `main` is the only remote branch, the release tag is absent and the local commit matches the verified remote head.

```sh
git tag -s 0.1.0 -m 0.1.0 &&
  git verify-tag 0.1.0
```

Check that `git rev-parse 'refs/tags/0.1.0^{commit}'` resolves to the approved commit. Publish only the verified tag with `git push --no-follow-tags origin refs/tags/0.1.0`. Compare both remote objects from `git ls-remote origin refs/tags/0.1.0 'refs/tags/0.1.0^{}'` with `git rev-parse refs/tags/0.1.0 'refs/tags/0.1.0^{commit}'`.

Wait for the release workflow to pass, then [verify the downloaded archive, checksum and provenance](../.github/SECURITY.md#verifying-release-artifacts). Check the README badges and release links after the release exists.

## Verification and retries

The workflow checks the annotated tag and commit signatures through GitHub. The tag message must equal the version in `pyproject.toml`, the event and checkout must resolve to the tagged commit, and that commit must be reachable from `main`. The workflow archives the verified commit, checks its SHA-256 and attests the public archive. It checks the remote tag object again immediately before creating the release. The tag can still move after that check, so compare the remote refs and verify provenance after publication.

To retry a failed run, inspect the remote tag and any draft or published release first. With the expected tag still in place, run `gh workflow run release.yml --ref 0.1.0 -f tag=0.1.0`. The selected ref and input must agree. Push and manual runs for that tag share a concurrency group.

An existing release must use the exact tag as its title, have an empty description and contain only the archive and its named checksum. A rerun checks those fields, compares the decompressed tar stream with the rebuilt archive and verifies public provenance against the workflow, tag ref and commit. It creates no new attestation or assets for an existing release. A draft, a prerelease, a mismatched file or an unexpected lookup error stops the run. Inspect the failure with the owner before changing any published file, draft or tag.

## Later releases

Record each change under `## [Unreleased]` in `CHANGELOG.md`, in the pull request that makes it.

Change the version through a pull request. Commitizen's `version_files` in `pyproject.toml` cover `pyproject.toml` and `functions/zdx-version.zsh`. Refresh `uv.lock` with `uv lock`, then rename `## [Unreleased]` to `## [X.Y.Z] — YYYY-MM-DD`. Add the `[X.Y.Z]:` release link and open an empty `## [Unreleased]` section above the new version. Set the `[Unreleased]:` compare link to start from the new tag. Name the new version in `AGENTS.md`, `README.md`, `docs/README.md`, `docs/installation.md` and `docs/suites.md`, so the tagged tree documents its own release. `test/zdx_contract.bats` fails while these places disagree. After the merge, tag the commit on `main` as above.
