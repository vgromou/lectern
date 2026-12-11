# Third-party notices

Lectern includes the following third-party software. Versions are pinned exactly.

## Swift packages

| Package | Version | Licence | Used for |
|---|---|---|---|
| [swift-markdown](https://github.com/swiftlang/swift-markdown) | 0.9.0 | Apache-2.0 | Markdown outline, word count, code blocks |
| [swift-cmark](https://github.com/swiftlang/swift-cmark) (gfm branch, via swift-markdown) | see `LecternKit/Package.resolved` | BSD-2-Clause | CommonMark/GFM parsing |

## JavaScript (bundled in the Markdown renderer)

Pinned in `web/package.json` and `web/package-lock.json`; built into `LecternUI/Resources/Web` by `scripts/build-web.sh`.

| Package | Version | Licence | Used for |
|---|---|---|---|
| [markdown-it](https://github.com/markdown-it/markdown-it) | 15.0.3 | MIT | Markdown to HTML |
| [markdown-it-footnote](https://github.com/markdown-it/markdown-it-footnote) | 4.0.0 | MIT | Footnotes `[^1]` |
| [markdown-it-mark](https://github.com/markdown-it/markdown-it-mark) | 4.0.0 | MIT | `==highlight==` |
| [markdown-it-deflist](https://github.com/markdown-it/markdown-it-deflist) | 4.0.0 | MIT | Definition lists |
| [markdown-it-sub](https://github.com/markdown-it/markdown-it-sub) | 2.0.0 | MIT | `~sub~` |
| [markdown-it-sup](https://github.com/markdown-it/markdown-it-sup) | 2.0.0 | MIT | `^sup^` |
| [markdown-it-container](https://github.com/markdown-it/markdown-it-container) | 4.0.0 | MIT | `:::tip` containers, MkDocs admonitions |
| [markdown-it-attrs](https://github.com/arve0/markdown-it-attrs) | 5.0.1 | MIT | `{#id .class width=250}` |
| [markdown-it-task-lists](https://github.com/revin/markdown-it-task-lists) | 2.1.1 | ISC | Checkboxes |
| [markdown-it-front-matter](https://github.com/ParkSB/markdown-it-front-matter) | 0.2.4 | MIT | Front matter as a properties card |
| [markdown-it-github-alerts](https://github.com/antfu/markdown-it-github-alerts) | 1.0.1 | MIT | `> [!NOTE]` alerts |
| [highlight.js](https://github.com/highlightjs/highlight.js) | 11.12.0 | BSD-3-Clause | Code highlighting and language detection |
| [KaTeX](https://github.com/KaTeX/KaTeX) | 0.19.1 | MIT (fonts: SIL OFL 1.1) | Formulas, loaded lazily |
| [Mermaid](https://github.com/mermaid-js/mermaid) | 11.17.2 | MIT | Diagrams, loaded lazily |
| [esbuild](https://github.com/evanw/esbuild) | 0.28.2 | MIT | Build tool only (not shipped) |

`mermaid.min.js` includes its own dependencies, all permissive: d3 and its modules (ISC; d3-ease, d3-sankey: BSD-3-Clause),
dagre-d3-es, cytoscape, cytoscape-cose-bilkent, cytoscape-fcose, cose-base, layout-base, khroma, lodash-es, es-toolkit, marked,
roughjs, stylis, dayjs, uuid, ts-dedent, @braintree/sanitize-url, @iconify/utils, @mermaid-js/parser, @upsetjs/venn.js (MIT),
@chevrotain/types (Apache-2.0), DOMPurify (used under Apache-2.0, dual-licensed with MPL-2.0), delaunator and internmap (ISC),
entities (BSD-2-Clause), robust-predicates (Unlicense). markdown-it brings linkify-it, mdurl, uc.micro and punycode.js (MIT).
Mermaid 12 was not used because it bundles elkjs (EPL-2.0 or GPL-3.0).

## Licence texts

The full licence texts are in the packages' repositories at the pinned versions:
Apache-2.0 (swift-markdown), BSD-2-Clause (cmark-gfm), and for the JavaScript packages in each package's `LICENSE` file
(`npm ci` in `web/` restores them). The KaTeX fonts are under the SIL Open Font License 1.1.
