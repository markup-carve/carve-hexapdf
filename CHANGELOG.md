# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.4] - 2026-12-31

### Fixes

- A cross-reference (`</#id>`) prints the text of its heading, or the label and number of its caption (`Figure 1`, `Figure 1b`). It printed the id (#107).
- References inside an extension such as `:spoiler[...]` are resolved. A leaf extension line (`::name[...]`) keeps symbols, literal spans and other inline content that was dropped (#107).
- A mention with a label prints the label, and citation definitions are no longer printed (#107).
- A block that fits on no page is drawn once, as plain text. Rows appeared twice and blank pages were left behind (#100).
- A PNG with cut-off data draws its alt text with a warning. It stopped the whole render (#100).
- A link inside link text no longer replaces the outer target, links around embedded images and rendered formulas can be clicked, and email autolinks show the address without `mailto:` (#101).
- An unresolved reference keeps its brackets, key and attributes, and an include that was not expanded is drawn as its complete directive (#101).
- Code blocks and line blocks keep their indentation, and a line block no longer loses its content. An escaped space is drawn, so `10\ kg` no longer becomes `10kg` (#102).
- Every task shows its own mark (`[/]`, `[?]`, `[-]`), ordered tasks keep their numbers, and items without a task keep their list marker. The number column grows with the widest number (#102).
- Text joined by no-break spaces that is wider than its line breaks where the line is full. The render never finished (#102).
- A table that continues on another page repeats its header text, which was blank from the second page on, and a link to the id of a table row leads to that row (#103, #109).
- Highlighted text has its background color, which `highlight_color:` and the `highlight` style control (#104).
- Labels of divs, admonitions and directives, and the titles of directives, are drawn. An endnote that starts with a block has its number (#104).

### Improvements

- With carve-lang 0.2.4, a document reads at most 1,000 includes, refused ones counted too. Later ones are drawn as written (#108).
- Ordered lists are numbered as written: `iv.`, `b)` and `3.` were all drawn as `1.`, `2.`, `3.` with a period (#106).
- The first `::: footnotes` outside any container prints the notes there. A document without it keeps them at the end (#106).
- `{widths="20,80"}` sets the column widths of a table, each at least 7% of the table (#103).

## [0.2.3] - 2026-12-19

### Improvements

- The test suite runs against carve-lang 0.2.3, the current release of the engine. The dependency range stays `>= 0.2.1, < 0.3.0`, so an install picks up 0.2.3 with no change on your side (#98).

## [0.2.2] - 2026-12-13

### Breaking

- Local images load only from the document's directory and `include_root:`, or from the working directory when a String is rendered without a `source_path:`. An absolute path, `../` or a symlink that leads elsewhere draws the alt text and prints a warning. Pass `image_roots:` to name other directories, or `image_roots: []` to refuse local files. Rendering untrusted documents before this change could copy any image or PDF the process can read into the output (#94).

### Fixes

- `render_from_file` resolves relative image paths against the document's directory. They resolved against the working directory, so rendering from elsewhere lost the images (#94).
- An image HexaPDF cannot read, such as an SVG or a damaged file, draws its alt text with a warning. It stopped the whole render (#96).
- A table with header rows only, and one with an empty row, no longer raise (#96).
- A block that fits on no page, such as 26 nested quotes, is drawn as plain text with a warning. It stopped the whole render (#96).
- A math or diagram renderer that returns something other than an image leaves the source in the PDF. A diagram's text was lost, and inline math raised (#96).
- Percent-encoded `data:` image URIs are decoded (#96).
- A link to an id in the same document, `[text](#id)` or `</#id>`, jumps to its place in the PDF. It opened `#id` as a web address, which leads nowhere. A link to an id the document does not have is drawn as plain text (#97).
- A footnote reference without a definition keeps its source spelling instead of vanishing (#96).

### Improvements

- `SOURCE_DATE_EPOCH` fixes the PDF dates and file ID, so two builds of the same document are identical (#94).

## [0.2.1] - 2026-12-12

### Fixes

- Prepare the PDF renderer for the carve-lang 0.2.1 tree and engine contract (#91).

### Improvements

- Raise the carve-lang dependency floor to 0.2.1 (#91).
- README badges (#90).

## [0.2.0] - 2026-12-04

carve-hexapdf reads the Carve 0.2 tree and needs carve-lang 0.2. Navigation extensions now reach the PDF, and a `{.page-break}` thematic break starts a new page.

### Breaking

- Ported to Carve 0.2: the renderer reads the 0.2 tree (AST contract 2.0) and requires carve-lang `>= 0.2.0, < 0.3.0`. Captions are caption nodes on the block they describe (0.2 has no figure node), and divs draw their quoted title (#73).
- Ruby 3.2 or newer is required, as in carve-lang 0.2 (#87).
- Include warnings carry the engine's `code` (`include-not-found`, `include-outside-root`, `include-cycle`), and `on_includes:` dependencies carry `path`, `from`, `read` and `file` instead of `resolved` and `denial` (#73).
- `profile:` no longer changes the parse; a 0.2 profile restricts the HTML render (#73).

### Improvements

- `extensions:` selects the engine's standard extensions. The navigation extensions (autolink, heading numbers, permalinks, table of contents) are drawn from the render view (#77, #78).
- A top-level `{.page-break}` thematic break starts a new page instead of drawing a bar; a break on an empty page adds no blank page (#83).
- Named snippets are drawn as their value where they are used (#86).

### Release preparation

- The 0.2 port moved to main (#74), with engine readiness checks and interim binding pins (#75, #76, #79). The published `carve-lang` 0.2.0 gem replaces those interim pins.
- Removed the obsolete substitution node from the inline vocabulary (#82) and updated documentation after the branch switch (#84). The release changelog was completed against the merged work (#88).

**Full Changelog**: https://github.com/markup-carve/carve-hexapdf/compare/v0.1.7...v0.2.0

## [0.1.7] - 2026-11-12

The default fonts no longer crash the render: `x <= 10` and CJK text now produce a PDF.

### Fixes

- Text the font cannot draw no longer aborts the render. With the default Type1 fonts, `<=`, `>=` and `!=` print as written instead of `≤ ≥ ≠`, and other characters without a glyph print as `?` with a warning; a TrueType `base_font:` draws them (#70, #71).

**Full Changelog**: https://github.com/markup-carve/carve-hexapdf/compare/v0.1.6...v0.1.7

## [0.1.6] - 2026-11-12

Definition lists and table cell alignment now reach the PDF, the gem loads on Ruby 3.4, and the engine moves to carve-lang 0.1.14.

### Fixes

- Definition list terms and descriptions are drawn; they were dropped from the page on every engine (#66).
- `require "carve/hexapdf"` works on Ruby 3.4, where `base64` is no longer a default gem (#64).

### Improvements

- Table cells keep their horizontal alignment, from the cell or its column's header (#67).
- Developed and tested against carve-lang 0.1.14. Its braced alignment spelling (`|={>}`) right-aligns the column; a first-line `---` now opens frontmatter that runs to the end of an unclosed document, so nothing below it is drawn (#68).

**Full Changelog**: https://github.com/markup-carve/carve-hexapdf/compare/v0.1.5...v0.1.6

## [0.1.5] - 2026-10-24

Ruby interchange text now appears in rendered PDFs, and tables with span markers render without a PDF layout error.

### Fixes

- Ruby base text and annotations render together instead of losing the annotation (#58).
- Tables with ownerless span markers or a header rowspan crossing into body rows render without a PDF layout error (#60).

**Full Changelog**: https://github.com/markup-carve/carve-hexapdf/compare/v0.1.4...v0.1.5


## [0.1.4] - 2026-10-23

### Fixed

- A table continuation row (`+ x |`) joins its cell with one space, as the spec
  renders it; the two halves used to run together (`1x`) (#54).
- A CriticMarkup substitution reaches the page on carve-lang 0.1.3 and older,
  which publish its halves as `oldText`/`newText` strings; both halves used to
  be dropped (#55).

## [0.1.3] - 2026-10-08

### Fixed

- **A referenced footnote's body no longer vanishes from the page.**
  `register_footnote` matched a reference to its definition through
  `footnote_ref[:id]`; the engine renamed that field to `label`, so no
  definition resolved and the note text never reached the endnote section. The
  marker still numbered itself, so a page kept `[2]` and silently lost what it
  pointed at. Both spellings are accepted now.
  markup-carve/carve-hexapdf#47
- **Cross-references reach the page.** The inline dispatcher had an arm for
  `cross_ref` while the engine publishes `heading_ref`, so every `</#id>`
  contributed nothing at all: `See </#Plan>.` drew `See .`. A resolved
  reference is drawn as a link over the target heading's text, an unresolved
  one back in its `</#id>` source spelling, which is how the HTML target
  renders it. markup-carve/carve-hexapdf#48
- **The example PDFs match the engine the gemspec supports.** They had been
  generated by carve-lang 0.1.0, the version the floor excludes, and
  `examples/generate.rb` would silently use a `carve-rb` checkout that merely
  happened to sit beside this one. The sibling is opt-in through
  `CARVE_RB_PATH` now, the same variable the `Gemfile` reads.
  markup-carve/carve-hexapdf#49

### Changed

- Requires carve-rb v0.1.7 (carve-lang 0.1.7), up from an unreleased revision
  32 commits and two releases behind it. A document containing a single `|`
  followed by an attribute block used to abort the native extension with a
  fatal `byte range starts at 1 but ends at 0`, killing the process rather than
  raising, so a batch render died on five bytes of valid input; it now renders
  as paragraph text. Cross-references, glossary terms and numbered captions
  also compare case exactly on this engine.

## [0.1.2] - 2026-09-19

### Fixed

- **A substitution no longer vanishes from the page.** The inline renderer
  dispatched on `critic_substitute` and read `new_text`; the engine publishes
  `substitution`, whose halves are the inline arrays `old` and `new`
  (markup-carve/carve-js#1827). The arm never fired, and the node has no
  `children`, so the fallback rendered nothing at all. Both halves now reach the
  page, struck for the replaced run and underlined for the replacement, matching
  the reference ANSI and HTML renderers.
  markup-carve/carve-hexapdf#39
- **Inserted and deleted runs are decorated again.** The same mismatch on two
  more arms: the dispatch read `critic_insert` and `critic_delete` where the
  engine publishes `insert` and `delete`. Their text still reached the page
  through the fallback, so what was lost was the underline and the
  strikethrough, leaving an editorial mark indistinguishable from body text.
  markup-carve/carve-hexapdf#41

### Added

- `Carve::Hexapdf.render_from_file(path)` renders the Carve document at `path`
  with its `{{ path }}` includes expanded, contained to the file's own directory
  by default and to `include_root:` when one is named. String input stays
  literal. `on_includes:` hands the caller the warnings and the dependency
  identities; without it the sanitized warnings go to stderr. `extensions:` and
  `profile:` are accepted on that path and reach an included child.
  markup-carve/carve-hexapdf#36

### Changed

- The development engine pin moves to carve-rb `main`, past
  markup-carve/carve-rb#130, which exposes `Carve.parse_with_includes`, carries
  the render options into a child, and publishes the substitution halves as
  inline arrays. The supported consumer range is unchanged: no released
  `carve-lang` carries the new halves yet, so a consumer resolving through that
  range still sees a substitution render as nothing until carve-rb publishes.

## [0.1.1] - 2026-08-27

### Changed

- The development pin moves to released `carve-lang` 0.1.2, so the suite covers
  the current embedded engine and output surface. The supported consumer range
  remains `>= 0.1.1, < 0.2.0`: 0.1.1 still satisfies this renderer's API and
  security requirements. On the engine's own 0.x scheme `0.1` is the major and the third digit
  the minor, so the previous open range admitted, by the engine's own rules, a
  release declared breaking - and this gem reads an AST whose node vocabulary
  was already renamed once inside 0.1
  ([#26](https://github.com/markup-carve/carve-hexapdf/issues/26)).

## [0.1.0] - 2026-08-19

### Added

- Initial release: `Carve::Hexapdf.render`, `.render_ast`, and `.render_file`
  to render Carve markup to PDF via the pure-Ruby HexaPDF engine.
- AST walker mapping Carve blocks to HexaPDF text/list/table/container/image
  boxes and Carve inline nodes to styled text runs.
- All inline emphasis renders with its decoration: strong/italic/bold-italic
  (font variants), underline, strikethrough, superscript, subscript, and
  highlight; critic insert/delete map to underline/strikethrough; footnote
  references render as superscript.
- Tables with header rows and full **row / column span** resolution (`^` / `<`
  markers map to HexaPDF `row_span` / `col_span`).
- Math and diagram fences render as embedded raster images via optional
  `renderers:` callables (`:math`, `:mermaid`, `:graphviz`, `:chart`), degrading
  to monospace source when no renderer is supplied.
- Images (block and inline) embedded from local file paths or `data:` URIs.
- Footnotes (inline `^[..]` and referenced `[^id]`) render as superscript
  `[n]` markers with their bodies collected into a numbered endnote section.
- Task-list checkboxes are drawn in the list marker column, so item text and
  nested lists align like any other list.
- Renderer callables may return `{ bytes:, width:, height: }` to control the
  drawn size, so high-DPI rasters embed crisply.
- Hierarchical `styles:` support through `Carve::Hexapdf::StyleMap` for
  restyling headings, code, links, highlights, admonitions, tables, images,
  math fallbacks, and other renderer surfaces; the `base_font:`, `code_font:`,
  `link_color:`, and `highlight_color:` keyword options are convenience sugar
  under the style map.
- Graceful degradation: unknown nodes fall back to text/children, remote image
  URLs show alt text, raw HTML and comments are dropped; the renderer never
  raises.

[Unreleased]: https://github.com/markup-carve/carve-hexapdf/compare/v0.1.1...HEAD
[0.1.1]: https://github.com/markup-carve/carve-hexapdf/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/markup-carve/carve-hexapdf/releases/tag/v0.1.0

- **Composite figures render as one grouped float.** A bare `::: figure`
  container is one numbered figure of ordered panels (Carve PART 9 section 4c,
  AST node `figure_group`). Its panels, the content preserved between them and
  the group caption are laid out as a single box a page break may not enter,
  and each panel keeps its own caption the same way, so the caption that numbers
  the figure cannot land on the page after it. A group too tall for a page
  splits rather than failing the render, panels still in source order. A
  `.columns-N` hint is honored when the page can give every column
  `figure.group.min_column_width` points and is otherwise ignored in favor of a
  stack - every panel is drawn either way. Two new style keys, `figure.group`
  and `figure.group.caption`. The parser this gem consumes does not produce the
  node yet; `render_ast` accepts one from any engine that does.

### Fixed

- **The `carve-lang` floor moves to `>= 0.1.1`.** At `>= 0.1` a consumer could
  resolve carve-lang 0.1.0, which predates the Carve 0.1.3 security release and
  renders a list-valued URL attribute unsanitized - so this gem's own suite
  could be green while every install of it carried a vulnerable engine. 0.1.1 is
  the rebuild onto carve-rs 0.1.3.

- **A table's caption no longer loses the whole document.** `table.caption`
  sits under `table` in the style chain, so it inherited `cell_padding` - a
  property this renderer reads itself and HexaPDF has never heard of - and
  splatting it into the caption's text box raised `NoMethodError`. Every
  captioned table was affected; no fixture had captioned one.

- **A resolved no-break space renders instead of killing the render.** The
  engines publish U+E000 in a text value to stand for a no-break space the parser
  resolved - from an escaped space (`a\ b`) or a line block's preserved
  indentation - and PART 12 says a consumer maps it to its target's no-break
  space and must not emit it. It was drawn as-is, and the default Type1 font has
  no glyph for a private-use codepoint, so an ordinary escaped space raised
  `HexaPDF::MissingGlyphError` and produced no document at all. It now maps to
  U+00A0 in text, inline code, code blocks and image alt text.

- **Four more inline nodes reach the page instead of vanishing.** `symbol`,
  `literal_inline`, `caption_number` and `inline_extension` each carry their
  content in `name`, `content` or `n` rather than in `children`, and the inline
  fallback emits children only - so they contributed nothing at all: no error, no
  placeholder, just missing text. A captioned figure rendered its caption without
  its number. The `emoji` arm had also gone dead when that type was renamed to
  `symbol` upstream; both names are accepted now. What each prints follows the
  reference engine's plain-text target. `heading_ref` and `substitution` are still
  dropped and are pinned as known gaps, since each needs a decision rather than an
  arm.

- **Bold, italic, underline, strike, superscript and subscript reach the page
  again.** Each emphasis sort is its own node type now, not one `emphasis` node
  carrying a `kind` (carve-rb#32). The renderer matched only `emphasis`, so all
  seven fell through to the default branch: the text still rendered, in the
  regular face with no decoration, and the PDF stayed valid - which is why the
  smoke test kept passing. `/*both*/` is a single `strong` carrying
  `boldItalic`, so the italic is read off the flag rather than inferred from
  nesting.

- **Footnote endnote numbers are back, and the body appears once.** Definitions
  used to arrive as a `footnote_defs` map on the root; PART 12 fixes the root at
  three fields, so they moved into the tree as `footnote` block nodes carrying a
  `label` (carve-rb#19, #21), and the inline became `footnote_ref` /
  `inline_footnote` rather than `footnote`. Reading the old root field found
  nothing, every reference failed to resolve, and the `[1]` markers silently
  vanished while the bodies still rendered. A definition is now relocated to the
  endnote section wherever it sits, including inside a container.

  Both old spellings are still accepted, so an AST stored by an earlier version
  renders the same.

- **An escaped character no longer vanishes from the page.** `escaped_text` is
  its own inline node (carve#350), and it carries no children - so without an
  arm of its own it fell through to the branch that emits children and rendered
  nothing at all. `a\-b` came out as `ab`. The same silent-drop shape as the
  smart-punctuation node before it (carve#355).

  Dormant until the engine behind `Carve.parse` emits the node; handled here
  first so the bump lands into a renderer that already copes.
