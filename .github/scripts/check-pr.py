"""Verify the GitHub comparison for the exact pull request event being checked."""

import json
import re
import subprocess
import sys

SUBJECT = re.compile(
    r"(?:feat|fix|docs|chore|refactor|test|perf|ci|build|revert)"
    r"\((?:sys|dev|init|docs|repo|deps)\)!?: [a-z0-9][^\r\n]*"
)
DEPENDABOT = "dependabot[bot]"


def verify(pr, pages):
    if not SUBJECT.fullmatch(pr["title"]):
        raise ValueError("The pull request title needs a scoped Conventional Commit subject.")

    commits = [item for page in pages for item in page["commits"]]
    ids = {item["sha"] for item in commits}
    if (not commits or len(commits) != pr["commits"] or len(ids) != len(commits)
            or pr["head"]["sha"] not in ids):
        raise ValueError("The comparison does not contain the full pull request commit set.")

    dependabot_pr = pr["user"]["login"] == DEPENDABOT
    for item in commits:
        sha = item["sha"]
        if not re.fullmatch(r"[0-9a-f]{40}", sha):
            raise ValueError("The comparison returned an invalid commit ID.")
        commit = item["commit"]
        if commit["verification"]["verified"] is not True:
            raise ValueError(f"{sha}: GitHub could not verify the commit signature.")
        message = commit["message"]
        if not SUBJECT.fullmatch(message.partition("\n")[0]):
            raise ValueError(f"{sha}: the commit needs a scoped Conventional Commit subject.")
        if dependabot_pr:
            if (item.get("author") or {}).get("login") != DEPENDABOT:
                raise ValueError(f"{sha}: a Dependabot PR contains a commit from another author.")
            continue

        identities = {
            f'{identity["name"]} <{identity["email"]}>'.casefold()
            for identity in (commit["author"], commit["committer"])
            if identity["name"].strip() and identity["email"].strip()
        }
        # This is a commit message. A "---" line does not start a patch.
        # Git delimits trailers with LF. Keep other separators inside values.
        trailers = subprocess.run(
            ["git", "interpret-trailers", "--parse", "--no-divider"],
            input=message.encode("utf-8"),
            capture_output=True, check=True,
        )
        for trailer in trailers.stdout.decode("utf-8").split("\n"):
            key, _, value = trailer.partition(":")
            if key.casefold() == "signed-off-by" and value.strip().casefold() in identities:
                break
        else:
            raise ValueError(f"{sha}: missing DCO trailer from the author or committer.")


if __name__ == "__main__":
    try:
        with open(sys.argv[1], encoding="utf-8") as event:
            verify(json.load(event)["pull_request"], json.load(sys.stdin))
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
