# Progress

| Stage | Status | Notes |
|---|---|---|
| 1. Skeleton | done | XcodeGen project, 3 apps, 3 Quick Look extensions, LecternUI framework, UTIs, samples, CI |
| 2. LecternKit | done | JSON/JSONC/JSON Lines, XML and plist parsers with all-errors lists, Fix, paths, serialisers, lexers, value analysis, search, Markdown outline/stats/dialects/code languages; 65 tests, 345 assertions |
| 3. Shell UI | done | ReaderWindow (sidebar modes, toolbar capsules, search, inspector, glass error/dirty capsules, toast, bottom overlays), TextKit 2 SourceTextView (line numbers, folds, lazy colours, wavy errors, pills), edit buffer with Save / Save As copy / Revert, menus, Settings, colour assets, string catalog sync; 14 UI tests |
| 4. JSON app | done | NSOutlineView tree (type colours, previews, counts, date/colour/big-number/JSON-in-string hints, thumbnails, hover actions, multi-select copy), folded text view with file line numbers, in-place tables, inspector cards, format menu, date switch, path bar with 4 formats, Structure and Search Results sidebars, `$.path` queries, Fix and Open as JSONC; 13 new UI tests including offscreen snapshots |
| 5. XML app | done | Shared tree with JSON; `@attr "value"` rows (namespaces dimmed), text-only elements on one row, folded previews `attr="v…" ‹children›`, #text/#cdata/comment/PI rows, Comments toggle, element/CDATA/empty/bytes hints, in-place tables for repeated records, folded pretty text with expanded-text line numbers, Property List mode (auto for `<plist>`, PlistBuddy/key path/Swift paths, Copy as JSON), XPath/CSS paths and `/path` queries, inspector (namespace, counts, depth, line, value cards), all errors for broken files; 10 new UI tests |
| 6. Markdown app | done | markdown-it renderer in a WebPage (front matter card, GitHub alerts and Obsidian callouts, issue IDs, wiki links, highlight, spoilers, footnotes, task lists, admonitions, `[[_TOC_]]`, sub/sup, attrs), code blocks with auto/manual language and per-file memory, copy, Mermaid and KaTeX loaded lazily, PlantUML local or by consent, 10 dialects with notes, floating and sidebar contents, search across rendered text and code with section counts, source view with code highlighted by language, ⇧ tap toggle keeping the section, zoom, narrow/full-width column, copy as Markdown, plain text and RTF; 11 new UI tests and 3 LecternKit tests |
| 7. Quick Look | not started | |
| 8. Performance | not started | |
| 9. Release | not started | |
