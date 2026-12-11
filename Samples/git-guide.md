---
author: Platform team
updated: 1 December 2026
tags: git, process
---

# Git Guide for the Team

Short rules we follow so the repository history stays readable and releases stay predictable. The rules are discussed in issue MD-142; newcomers should read [[Onboarding]] first.

> [!NOTE]
> This file is read-only. Changes go through a pull request to the `docs` repository.

## Branches

The main branch is `main`. It **always** builds and passes the tests, and nobody pushes to it directly.

```mermaid
gitGraph
  commit id: "init"
  branch feature
  checkout feature
  commit id: "search"
  commit id: "tests"
  checkout main
  merge feature
  branch release
  commit id: "fix"
  checkout main
  merge release
```

### Branch names

| Prefix | Purpose | Example |
| --- | --- | --- |
| `feature/` | New functionality | `feature/search-panel` |
| `fix/` | Bug fix | `fix/MD-142` |
| `chore/` | Dependencies, build, configs | `chore/bump-swift` |

### Protected branches

The `main` and `release/*` branches are protected: merging only through a pull request with a reviewer's approval and a green build.

> [!WARNING]
> Never run `git push --force` on protected branches: it ~~rewrites~~ destroys other people's work.

## Commits

One commit, one logical change. Three small commits are better than one for the whole task.

### Message format

The first line is up to 72 characters, in the imperative mood. The body explains ==why== the change is needed, not what changed in the code.

```text
feat(reader): add search in the document

Search highlights matches and moves
to the next one on Enter. Closes MD-142.
```

The `commit-msg` hook checks the format. The block below has no language in the markup; the reader detected it on its own:

```
import re, sys

PATTERN = re.compile(r"^(feat|fix|chore)(\(.+\))?: .{1,72}$")

def main(path: str) -> int:
    with open(path, encoding="utf-8") as f:
        title = f.readline().strip()
    if not PATTERN.match(title):
        print("Invalid commit format:", title)
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
```

## Code review

The reviewer answers within a working day. The author does not merge the branch until every discussion is resolved.

```
@startuml
actor Author
participant "CI" as CI
participant "Reviewer" as R
Author -> CI : push to feature/*
CI --> Author : build is green
Author -> R : pull request
R --> Author : comments
Author -> R : fixes
R -> CI : approval and merge
@enduml
```

> A review is a conversation about the code, not a judgement of the author.

Before asking for a review:

- [x] The build is green

- [x] The description links to the issue

- [ ] The documentation is updated

<details>
<summary>What to do if the reviewer has been silent for more than a day</summary>

Write in the team channel and reassign the review to the person on duty. The person on duty is named in the pinned message.
</details>

Access to the test server: login `review`, password ||ask the person on duty||.

## Build and CI

Every pull request runs the tests on macOS:

```yaml
name: CI
on:
  pull_request:
    branches: [main]
jobs:
  test:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v4
      - run: swift test --parallel
```

The target cycle time is ==no more than a day== from the first commit to the merge:

```latex
T_{\text{cycle}} = \sum_{i=1}^{n} \left( t^{\text{review}}_i + t^{\text{CI}}_i \right) \le 24\,\text{h}
```

## Releases

The release branch `release/x.y` is cut from `main` on Monday. It only takes fixes, which are then merged back into `main`[^1].

```
flowchart LR
  A[main] -->|Monday| B[release/x.y]
  B --> C{Tests passed?}
  C -->|yes| D[Tag vX.Y.Z]
  C -->|no| E[fix in release]
  E --> B
  D --> F[merge into main]
```

### Version tags

Every release is tagged following semantic versioning.

```bash
git tag -a v2.4.0 -m "Release 2.4.0"
git push origin v2.4.0
```

[^1]: This way a fix is not lost in the next release. More at [semver.org](https://semver.org).
