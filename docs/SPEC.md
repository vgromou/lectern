# Lectern specification

Version 1.0, 11 December 2026. This document collects the decisions made while designing the mockups. Where the spec and a mockup differ, the spec wins.

## 1. Product

**Lectern** is a family of lightweight macOS readers with raw-source editing:

| App | Formats |
|---|---|
| Lectern for Markdown | `.md`, `.markdown` and dialects (section 5) |
| Lectern for JSON | JSON, JSONC, JSON Lines (`.json`, `.jsonc`, `.jsonl`, `.ndjson`) |
| Lectern for XML | XML, Property List (`.xml`, `.plist`, `.rss`, `.atom`, `.svg` as XML) |

Principles:
- **Speed comes first.** A file opens instantly, unlike, say, Markdown in Notion. Parse time is shown in the window subtitle ("parsed in 3.2 ms").
- **Light, like Preview.** A native app, no Electron. It does not touch the network by default.
- **A professional tool.** No explanatory text in the UI, as few fields and buttons as possible, icon buttons.
- **Reading by default.** The editor is not loaded until the pencil turns it on.
- **No sign-in and no accounts inside the reader.**

Distribution: separate small apps on a shared core (Swift package `LecternKit`). Each app registers its own file types and its own Quick Look extension. At install time people choose which apps to install. Options:
- a `.pkg` with component selection;
- Homebrew casks (`lectern-markdown`, `lectern-json`, `lectern-xml`);
- a `.dmg` in GitHub releases.

## 2. Platform and look

- **OS.** macOS 26 and later, Liquid Glass. Reference apps for the look: Mail and Preview.
- **Official APIs only; glass is never drawn by hand:**
  - `DocumentGroup`;
  - `NavigationSplitView`;
  - `.toolbar` with `ToolbarItemGroup` and `ToolbarSpacer` (capsules);
  - `.searchable`;
  - `glassEffect` and `GlassEffectContainer` for floating elements: overlays, the error capsule, the table of contents;
  - `NSGlassEffectView` only for non-standard HUDs.
- **The window** works like Preview. The toolbar has no background and the document scrolls under it. Buttons are grouped into capsules. The sidebar button is an icon plus a menu of modes. The inspector is on the right (⌥⌘I). It runs the full height of the window like the sidebar, its button sits above it while it is shown, and its rows are grouped in faint cards as in Preview (label on the left, value on the right). Read-only text keeps the arrow pointer.
- **Themes.** Light and dark, Xcode-style syntax highlighting.
- **Scroll bars** have no track anywhere: a thin overlay thumb.
- **Menu bar.**
  - File: files in the folder, New, Save ⌘S, Save As… ⇧⌘S, Revert to Saved.
  - Edit: copying, Find… ⌘F, Go to Path….
  - View: modes, expand and collapse, time, zoom ⌘+ ⌘− ⌘0, panels.
- **Unavailable controls are disabled**, in the toolbar and in menus alike, never clickable with no effect. For example: Expand All when everything is open, Collapse All when everything is closed, zoom at its limits, Actual Size at the default size.
- **Expand All opens up to 50 000 rows at a time**, level by level. A small file opens fully; a huge one opens further with each press, so the window never freezes.

## 3. Shared features

### 3.1 Reading and source
- Every format has two views: **readable** (rendered Markdown, a tree for JSON and XML) and **source text**. The switch is a two-icon capsule in the toolbar.
- In the Markdown window and in previews, a short tap of ⇧ switches the view: press and release with no other key. It does nothing while the cursor is in a text field. Holding ⇧ is not used, because ⇧ with the scroll wheel is horizontal scrolling.
- Switching views keeps the position: the section in Markdown, the selected node in JSON and XML.

### 3.2 Editing the source
- Only the source text is editable. No WYSIWYG in Markdown, no node editing in the JSON and XML trees (changing types, drag and drop, "add key").
- The pencil in the toolbar or Edit → Edit Text turns on the editor in place.
- The editor has no panel of its own. It has line numbers, highlighting as you type, and soft wrap (in Markdown). An error is underlined with a wavy line, its line number is red, and a short message sits to the right of the line, as in Xcode.
- ⌘S saves; ⇧⌘S writes a copy named "name (copy).ext" and opens it. Esc or the pencil leaves editing. Earlier versions are kept by the system (macOS document versions).
- While there are unsaved edits the subtitle says "Edited · …". Outside the editor a capsule "Edited · not saved" hangs under the toolbar with Undo, Save and Save As… icons.
- The readable view shows the edited text: the document is parsed again.
- **Lines over 100 KB are not edited.** The system text engine lays out a line as a whole, so a minified file would freeze the editor. The pencil then offers to format the file (one value per line, saved only on ⌘S) when that makes every line short enough and the file is under 50 MB; otherwise it says the file cannot be edited. Text As in File is off for such files.
- Open question: how complete the editor should be (live Markdown preview, list continuation).

### 3.3 Search
- ⌘F opens a capsule field in the toolbar. Search ignores case and starts at 2 characters.
- Counter "3 of 11", Return / ⇧Return to step, Esc to leave. The current match is orange, the others yellow.
- Ancestors of a match are expanded. In the structure or contents sidebar, branches with matches show a count.
- The sidebar has a Search Results mode: path and snippet, an "All / Names (Keys) / Values" switch, and a "Show only matches in the tree" checkbox. In this mode the search field moves from the toolbar to the top of the sidebar, above the results.
- **Go to path.** A query that starts with `$` (JSON), `/` (XML) or `:` (plist) is a path. Return goes to the node.

### 3.4 Sidebar
A button with a menu: Hide Sidebar, then the modes:
- Structure or Contents;
- Files in Folder, with an "error" badge on broken files. A click shows the file in this window, as in Preview (a window with unsaved edits stays open beside it); ⌘-click or Open in New Window in the context menu opens it in a window of its own;
- Search Results.

### 3.5 Floating outline (all three apps)
- Markdown shows its table of contents; JSON and XML show the structure (the same entries as the Structure sidebar). It is hidden while the sidebar already shows that list. Sidebar menu and View menu: Floating Table of Contents / Floating Structure, ⌥⌘T.
- On the right, vertically centred, at most a third of the window high. A rail of dashes: dash length depends on the level, the active dash is darker. In the tree and text of JSON and XML the rows end before the rail.
- On hover the rail expands into a glass panel with the active item in the middle. Rows are inset like menu items and highlight on hover. A long list scrolls.
- A click selects the item at once and keeps it selected while the document scrolls smoothly there; the active item follows scrolling again once the reader scrolls.

### 3.6 Dates and times
- **Recognised:**
  - ISO 8601;
  - RFC 822 (RSS);
  - dates without a time;
  - Unix time in seconds and milliseconds, but only for keys with time-like names (`ts`, `createdAt`, `_at`, `expires`, `_ms`) and within the years 2000–2100.
- **By default** times are shown in the system time zone: "8 Dec, 12:12 MSK". The zone is always labelled.
- **Clicking the decoded date** switches every date in the document to the zone it was written in: "8 Dec, 09:12 UTC". The same switch is at the bottom of the window: "Local | Original".
- **The inspector** has two fields: Original (as written, with its zone) and Local (with relative time). When the value has no zone, the field says so: "not specified".
- The UI does not use wording like "your time" or "as in the file".

### 3.7 Copying
- A "Copy | ▾" capsule. The main button copies the whole document in canonical form. The menu copies it on one line, "as in the file", the selected node (⌘C) and the path.
- Tree rows show Copy Value and Copy Path on hover.
- Every code block in Markdown has its own copy button.

### 3.8 Errors in the file
- **All parse errors are collected, not just the first.** Messages are specific: "Line 3: Attribute value without quotes".
- **Window.** A compact glass capsule hangs under the toolbar and stays put while scrolling. It holds an icon, "N errors" (or "Error"), the text of the current error (click to go to the line), ⌄ next error, Fix (JSON only, unambiguous problems only) and the pencil.
- **Text.** The error line is highlighted, the problem is underlined with a wavy line, a short explanation sits on the right.
- **Preview.** A floating capsule "File is damaged · N errors" with no buttons. The source is shown with marks; the readable view is disabled.
- **Fix (JSON)** repairs only unambiguous problems: a missing comma, a trailing comma, unclosed brackets at the end. The result is checked by parsing again and shown as an unsaved edit.

### 3.9 Space bar preview (Quick Look)
- A Quick Look extension for each format. The preview always opens in the readable view: the tree or rendered text.
- Switch to the source with a short ⇧ or with the two-icon switch in the corner. On switching, a HUD with the view's name shows for 0.7 s.
- The preview has:
  - copy value and copy path on rows;
  - date hints;
  - the floating outline: contents for Markdown, structure for JSON and XML.
- The preview draws no button of its own to open the app: Quick Look's title bar already has "Open with Lectern …".
- The preview parses files fully, even large ones (a 312 MB JSON opens in it). Only files over 1 GB are not parsed: it shows their first 256 KB as text, with a note "Large file · 1.4 GB · showing the beginning".
- Needs a prototype: can a Quick Look extension read ⇧ through `NSEvent.modifierFlags` without taking focus.

### 3.10 Network and privacy
- Nothing goes to the network by default.
- Remote previews (images by URL) are turned on only by a setting or by a button on a specific link. Requests go through the system `URLSession`. Sign-in is not supported; on a 403 we show Open in Browser.
- A PlantUML server is used only with explicit consent, because the diagram source goes over the network.

## 4. Speed

- Opening a file never waits for heavy libraries: Mermaid (3.5 MB), KaTeX and the editor load lazily, only when needed.
- The JSON and XML trees are native (`NSOutlineView` or `List(children:)`), no WebView. Rows are created lazily.
- Value analysis (dates, colours, links) runs only for visible rows and is cached.
- Large files (tens of MB and more) are parsed in a streaming way, the text has a line index, and search runs in the background with cancellation. For XML: SAX parsing (`XMLParser`/libxml2); for JSON: our own streaming parser or a wrapper around simdjson.

## 5. Lectern for Markdown

- **Rendering.** A WebView (WebKit for SwiftUI) with markdown-it and plugins, all local. `swift-markdown` is used on the Swift side for the table of contents, search and word count.
- **Table of contents:** floating (3.5) or pinned in the sidebar. A status overlay at the bottom: words, reading time, dialect.
- **Code blocks:**
  - highlighting with highlight.js (190+ languages);
  - auto-detection among about 30 popular languages plus heuristics (shebang, `$ `), with an "auto" badge;
  - manual language choice from the block header, remembered per file;
  - a copy button of its own.
- **Diagrams and formulas are recognised in any dialect:**
  - Mermaid: language `mermaid`, a keyword on the first line, or `::: mermaid`;
  - PlantUML: language `plantuml` or `@startuml`. Rendered by a local `plantuml` if installed; otherwise by a server with consent; otherwise the source is shown;
  - KaTeX formulas.
  - Each such block has a Diagram / Code switch.
- **Dialects.** The base is CommonMark + GFM. Extensions turn on automatically from the constructs found; the dialect can also be chosen by hand:
  - GitHub (alerts, footnotes, task lists, `<details>`);
  - GitLab;
  - YouTrack (issue IDs, image sizes, stack traces);
  - Obsidian (wiki links, embeds, `==highlight==`, callouts);
  - Azure DevOps;
  - Docusaurus and VitePress;
  - MkDocs Material;
  - Pandoc;
  - spoilers.
  - Unknown constructs (shortcodes, MDX) are shown as text, without errors.
- **The source** is highlighted as markup; code inside ``` by its own language.

## 6. Lectern for JSON

- **View.** A tree by default, text with folding as the second view. Expansion state and selection are shared between the views. The menu has a Text As in File item.
- **Values and order:**
  - key order is kept as in the file; alphabetical sorting is for display only;
  - numbers are stored as the text from the file, integers above 2⁵³ are not rounded.
- **Tree:**
  - value colour by type;
  - collapsed nodes show a preview and a count with proper plural forms;
  - keyboard as in Finder;
  - multiple selection as in Finder: ⌘-click, ⇧-click, ⌘A.
- **A table** for arrays of similar objects; cells are clickable.
- **Paths:** JSONPath (default), JavaScript, jq, JSON Pointer, each with correct escaping.
- **Formats:** Auto, JSON (RFC 8259), JSONC, JSON Lines. The choice is remembered per file. A format that cannot read the file is disabled in the menu ("doesn’t read this file"); when no format reads it, all stay available.
- **The inspector** shows details by value type: date, colour, link, local image or video (space for a large preview), JSON inside a string, number (as in the file and as a double), container. The value itself is not repeated. The header has a copy button: indented JSON for a container, one line with ⌥.

## 7. Lectern for XML

- **Tree.** Attributes are the first rows inside an element (`@id "bk-101"`); they can be selected and copied, and have paths. `xmlns` declarations are dimmed. An element with only text takes one row: `title  The Master and Margarita`. A collapsed element shows its attributes and the names of its children.
- **Nodes.** Comments, CDATA, `#text` in mixed content and `<?…?>` instructions are separate rows. Comments can be hidden (View → Comments).
- **Namespaces.** The prefix is dimmed, the URI is shown in the inspector. An undeclared prefix is an error.
- **A table** for repeated elements (item, book). Columns are `@attributes` and child elements; the parent's other children stay tree rows.
- **Paths:** XPath (index only on repeats), XPath with indexes, CSS selector.
- **Property List.** A `<plist>` root is detected automatically and shown as dictionaries and arrays with types. Paths in PlistBuddy format (`:a:0:b`), dotted, or Swift. There is a Copy Whole plist as JSON item. At the bottom of the window you can switch to plain XML.
- **Parse errors, all at once:**
  - attribute value without quotes or without a value;
  - duplicate attribute;
  - `&` without an entity, unknown entity;
  - `<` in text;
  - unclosed tag;
  - closing tag does not match (including case);
  - extra closing tag;
  - second root element;
  - text outside the root;
  - unclosed comment or CDATA, `--` inside a comment;
  - `<?xml?>` not at the start of the file;
  - undeclared prefix.
- **Format and encoding** in the bottom overlay: "XML 1.0 · UTF-8 (auto)".
- **Not in version 1:** validation against XSD/DTD and showing SVG as an image.

## 8. Licence and contributing

- **Licence: PolyForm Noncommercial 1.0.0.** Reading, forking, modifying and distributing are allowed for noncommercial purposes. Commercial use needs separate permission from the author. The project is **source-available**, not open source by the OSI definition. The README says so plainly.
- **The `LICENSE` file** is added to the repository root by hand: GitHub does not offer this licence in its list. It is the official text from polyformproject.org. The line `Required Notice: Copyright (c) 2026 <copyright holder>` goes into `LICENSE` or `NOTICE`.
- **CLA.** Outside pull requests are accepted only after signing a simple agreement through CLA Assistant (a GitHub app, text in a Gist). Contributors keep authorship and give the author the right to distribute their contribution on any terms, including commercial ones and under another licence. That way outside code does not stop the author from changing the licence or selling the app.
- **The repository** uses SHA-1 objects (Git's default format, compatible with every host and tool).

## 9. Supporting the author (postponed)

Discussed and postponed until after the first release:
- an optional Support button in Settings, with no feature limits;
- channels: Boosty (for Russia), GitHub Sponsors, and, if sold on the App Store, an In-App Purchase "tip";
- a "supporter licence": a signed offline Ed25519 key activated by a `lectern://activate` link, with no server and no account.

Constraints: Stripe and PayPal do not pay out to Russian accounts; accepting foreign cards on Boosty has not been checked.

## 10. Open questions

- How complete the editor should be: live Markdown preview, list continuation.
- A ⇧ prototype in the Quick Look extension.
- JSON5, comparing two files, a jq-style filter, JSON Schema.
- For XML: XSD/DTD, SVG preview, streaming parsing of files over 1 GB.
- A final check that the name Lectern is free on the App Store and in Homebrew.
