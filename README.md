# PR Status

A Mac app that watches your open GitHub pull requests and tells you when one needs you: a merge conflict, a failed check, requested changes, a Claude review with findings, or a PR that is ready to merge.

It finds your open PRs in every repository your GitHub account can see. Hide the ones you do not want in Settings. If `gh` is signed in to more than one account, it watches all of them.

## Run it

You need macOS 14 or later, the Xcode command line tools and the GitHub CLI, signed in with `gh auth login`.

```bash
./build.sh
open "PR Status.app"
```

## How it works

- It asks the GitHub API once a minute, and every 20 seconds while checks are running. It also asks when your Mac wakes up.
- It only reads from GitHub. The token comes from `gh` and stays in memory.
- The last state it saw is in `~/Library/Application Support/PR Status/last-seen.json`, so each change alerts once.
- Conflicting files come from a trial merge in a private bare copy of the repository in the same folder. Your own checkouts are not touched.

## Tests

```bash
tests/run.sh
```
