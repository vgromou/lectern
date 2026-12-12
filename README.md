<p align="center">
  <img src="docs/images/lectern-icon.png" width="128" height="128" alt="Lectern icon">
</p>

<h1 align="center">Lectern</h1>

<p align="center">Fast, native readers for Markdown, JSON and XML on macOS 26</p>

<p align="center">
  <img src="docs/images/lectern-family.png" width="360" alt="Lectern Markdown, Lectern JSON and Lectern XML">
</p>

A family of lightweight native macOS readers: **Lectern Markdown**, **Lectern JSON** and **Lectern XML** (including property lists). A file opens for reading, its source text can be edited, and each app adds a Quick Look preview for the space bar in Finder. The apps are built with SwiftUI and AppKit for macOS 26 (Liquid Glass) and do not touch the network unless you ask.

Requirements and decisions: [specification](docs/SPEC.md), [decisions log](docs/DECISIONS.md), [progress](docs/PROGRESS.md).

## The apps

**Lectern Markdown** renders GitHub, GitLab, Obsidian, YouTrack, Azure DevOps, Docusaurus, Pandoc and chat dialects: front matter, alerts and callouts, task lists, tables, footnotes, wiki links and issue IDs, code with highlighting and language detection, Mermaid diagrams, KaTeX formulas and PlantUML. A floating table of contents, search across rendered text and code, and a source view with the same highlighting.

![Lectern Markdown](docs/images/git-guide-md.png)

**Lectern JSON** opens JSON, JSON with comments and JSON Lines as a tree: inline tables for arrays of objects, date, colour and big-number hints, JSON inside strings, paths in four notations, `$.path` queries, an inspector, and every error of a broken file with a Fix.

![Lectern JSON](docs/images/orders-json.png)

**Lectern XML** opens XML, RSS, Atom, SVG and property lists (XML and binary) as a tree with attributes, namespaces, comments and inline tables for repeated records, XPath, CSS and PlistBuddy paths, and every error of a broken file.

![Lectern XML](docs/images/catalog-xml.png)

## Install

Each release has a `.dmg` per app and one `Lectern-<version>.pkg` where you choose which apps to install. Homebrew casks (`lectern-markdown`, `lectern-json`, `lectern-xml`) are in [packaging/homebrew](packaging/homebrew).

## Build

Xcode 27 (macOS 26 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
xcodegen generate
xcodebuild -scheme LecternAll -destination 'platform=macOS' build test
swift test --package-path LecternKit
```

The Markdown renderer's web bundle is committed in `LecternUI/Resources/Web`; rebuild it after changing `web/src` with `scripts/build-web.sh` (needs Node). Release builds, disk images, the installer package and casks: `scripts/build-release.sh` and `scripts/make-pkg.sh`, see [docs/RELEASE.md](docs/RELEASE.md).

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE). You may read, fork, modify and distribute the code for noncommercial purposes. Commercial use requires separate permission from the author.

This is **source-available**, not open source by the OSI definition.

## Contributing

Pull requests are accepted after signing the CLA through CLA Assistant: contributors stay the authors of their work and allow it to be distributed on any terms.

## Third-party code

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
