# carve-hexapdf

Render the [Carve](https://github.com/markup-carve/carve) markup language to
**PDF** from Ruby, using the pure-Ruby [HexaPDF](https://hexapdf.gettalong.org)
document composition engine.

Carve source is parsed with [`Carve.parse`](https://github.com/markup-carve/carve-rb)
(from the `carve-lang` gem) and the resulting AST is walked onto a
`HexaPDF::Composer`:

- **Inline** nodes become HexaPDF styled text runs: `*strong*` and `/emphasis/`
  map to bold / italic font variants, `` `code` `` to a monospace font, links to
  a colored run with a clickable overlay. A link to an id in the same document
  (`[text](#id)`, `</#id>`) jumps to its place in the PDF, and one to an id the
  document does not have is drawn as plain text. A cross-reference (`</#id>`)
  prints the text of its heading, or the label and number of its caption
  (`Figure 1`, `Figure 1b` for a panel). A reference without a definition
  (`[text][key]`) keeps its brackets and its key.
- **Block** nodes map to HexaPDF boxes: headings and paragraphs to text boxes,
  lists to list boxes (ordered / unordered / task), tables to table boxes,
  block quotes / divs / admonitions to styled containers, and images to image
  boxes. Table cells keep their horizontal alignment (`|={>}` right, `|={~}`
  center, `|={<}` left), from the cell or from its column's header; vertical
  alignment is not drawn. `{widths="20,80"}` sets the column widths, each at
  least 7% of the table; widths that leave no room for the content are ignored,
  for every table in the same outer block. A table that continues on another page
  repeats its first header row.

## Install

```ruby
# Gemfile
gem "carve-hexapdf"
```

```sh
bundle install
```

`carve-hexapdf` depends on the published `carve-lang` 0.2 gem (a native gem
that builds the Carve engine via Rust) and on `hexapdf`. It reads the Carve 0.2
tree (AST contract 3.0). Building the native gem from source needs Rust and libclang.

## Usage

```ruby
require "carve/hexapdf"

# Carve syntax note: *...* is STRONG (bold), /.../ is EMPHASIS (italic).
pdf_bytes = Carve::Hexapdf.render(<<~CRV)
  = Report

  A paragraph with *bold*, /italic/, `code`, and a [link](https://example.com).

  |= Name |= Score |
  | Ann   | 42     |
  | Bob   | 7      |
CRV

# Write straight to a file:
Carve::Hexapdf.render_file("= Hello", "hello.pdf")

# Render an already-parsed / transformed AST:
ast = Carve.parse("= From AST")
pdf_bytes = Carve::Hexapdf.render_ast(ast)
```

For interchange `ruby` nodes, PDF text shows each pair as
`base(annotation)`, including `()` when the annotation is empty.

### Includes

A Carve document can pull another file in with `{{ path }}`. A String has no
identity of its own, so a directive in one stays literal; name the file instead
and it expands:

```ruby
pdf_bytes = Carve::Hexapdf.render_from_file("report/index.crv")
```

`render_from_file` READS Carve from a path and hands back PDF bytes.
`render_file` is its opposite pair: it takes Carve source and WRITES the PDF out,
and a directive in that source stays literal.

Containment defaults to the input file's own directory, so a sibling or a file
below it resolves and nothing above it does. `include_root:` moves that root:

```ruby
Carve::Hexapdf.render_from_file("report/index.crv", include_root: "/srv/docs")
```

The root must be **absolute**. A relative one is refused rather than resolved,
because resolving it lands on whatever directory the process happens to run in,
which is not a root anyone chose. The named document has to sit inside the root.

A target that cannot be read leaves the directive drawn as written, and the
reason goes to stderr: `include-not-found` for a missing file below the root and
`include-outside-root` for any target outside it, whether it exists or not. Pass `on_includes:` to take reporting over and
get the dependency identities with it:

```ruby
Carve::Hexapdf.render_from_file(
  "report/index.crv",
  on_includes: lambda { |warnings:, dependencies:, suppressed_warnings:|
    warnings.each { |w| puts "#{w[:code]}: #{w[:message]}" }
    dependencies.each { |d| puts "#{d[:path]} #{d[:read] ? d[:file] : 'not read'}" }
  }
)
```

Warnings and dependencies follow the 0.2 engine schema: a warning names its
cause in `code` (`include-not-found`, `include-outside-root`, `include-cycle`,
or, with carve-lang 0.2.4, `include-budget` past 1,000 includes, refused ones
counted too),
and a dependency carries `path`, `from`, `read` and, when it was read, the
`file` id below the root. The list holds at most 100 warnings;
`suppressed_warnings` is the number of further ones.

`extensions:` and `profile:` reach the engine on the include path; without a
root they raise rather than being dropped. In Carve 0.2 a profile restricts the
render, not the parse (C2-H-129), and this PDF renderer does not apply
profiles yet. `extensions:` takes Carve 0.2 standard extension names
(`carve.wiki`, `carve.details`, ...) and governs the parse of every included
file too. The navigation extensions (`carve.headingNumbers`,
`carve.headingPermalinks`, `carve.toc`, `carve.tocPlacement`, `carve.autolink`,
`carve.externalLinks`, `carve.headingLevelShift`, `carve.headingReference`,
`carve.linkPolicy`, `carve.tableChart`) are document transforms: they edit the view the engine
renders, not the parse tree, so with `extensions:` set the PDF is drawn from
that view. `carve.tableChart` needs carve-lang 0.2.4 and
adds no chart to the PDF, which shows the table.
Any other extension prints the fallback the engine gives it.

### Images

A relative image path resolves against the document's directory with
`render_from_file`, and against the working directory when you render a String.
Pass `source_path:` to give a String a directory of its own; `render_ast` takes
`image_base:` for the same purpose. A path written in an included file is relative
to the including document too, as in the engine's HTML.

Local images load only from that directory and from `include_root:`. An absolute
path, `../` or a symlink that leads elsewhere draws the alt text. A warning goes to
stderr, with the same wording for a missing file. `image_roots:` replaces those directories. Its entries must be
absolute:

```ruby
Carve::Hexapdf.render_from_file("report/index.crv",
                                image_roots: ["/srv/docs/report", "/srv/shared/logos"])
```

For untrusted documents, pass `image_roots: []` unless they need local images. It
refuses every local file; `data:` URIs still work.

### Reproducible output

With the `SOURCE_DATE_EPOCH` environment variable set to a Unix timestamp, the PDF
carries that date and a file ID derived from the document, so two builds with the
same gem versions and options are identical. A custom TrueType font is the
exception: HexaPDF writes the current time into the embedded font.

### Options

| Option | Default | Meaning |
| ------ | ------- | ------- |
| `page_size` | `:A4` | HexaPDF page size (e.g. `:A4`, `:Letter`) |
| `margin` | `45` | Page margin in points |
| `base_font` | `"Times"` | Proportional font family |
| `code_font` | `"Courier"` | Monospace font family |
| `link_color` | `"hp-blue"` | Fill color for links |
| `highlight_color` | `"fff3a3"` | Background color for `{=highlight=}` |
| `styles` | `nil` | Hierarchical style overrides (see below) |
| `renderers` | `nil` | Callables that turn math / diagram source into image bytes (see below) |
| `image_roots` | document directory and `include_root` | Absolute directories local images may load from |

### Characters the font cannot draw

The default fonts are the standard PDF Type1 fonts, which cover Western
European text only. The renderer never draws a character its font cannot
encode:

- A smart-typography glyph falls back to what the author wrote: `x <= 10`
  prints `x <= 10` in Times, `x ≤ 10` in a font that has the glyph.
- Any other character (CJK text, a literal `≤`) is drawn as `?`, with one
  warning per font and character on stderr.

For full Unicode output, pass a TrueType file as `base_font:` (and
`code_font:`), or add fonts to HexaPDF's `font.fallback` option.

## Styling

Pass `styles:` to restyle renderer output without patching the renderer. Keys are
hierarchical dotted names; more specific entries win before parent entries, and
user values win over defaults at the same key.

```ruby
Carve::Hexapdf.render(source, styles: {
  "heading" => { fill_color: "333333" },
  "code.block" => { box: { background_color: "fff8dd", padding: 8 } },
  "admonition.warning" => { box: { background_color: "fff0f0" } },
})
```

Resolution examples:

- `heading.1` resolves through `heading` and then `base`.
- `code.inline` resolves through `code` and then `base`.
- `admonition.warning` resolves through `admonition` and then `base`.
- `box:` hashes deep-merge; other values, including margin arrays, replace as a
  whole.
- `box:` only takes effect on keys that draw a surrounding box (`code.block`,
  `quote`, `admonition`, `definition_list`, `math`); on text-only keys it is
  ignored.
- `list` accepts only its structural properties (`item_spacing`,
  `content_indentation`); item text styling flows through `paragraph`.

Specificity comes first: `"heading" => { font_size: 30 }` does not override the
default `heading.1` size of `22`, but `"heading" => { fill_color: "333333" }`
does apply to all heading levels. To change all heading sizes, set
`heading.1` through `heading.6` individually.

Existing keyword options are sugar under `styles:` and explicit style entries
win: `base_font:` maps to `base.font`, `code_font:` to `code.font`,
`link_color:` to `link.fill_color`, and `highlight_color:` to
`highlight.background_color`.

| Key | Defaults |
| --- | -------- |
| `base` | `{ font: "Times" }` |
| `heading` | `{ margin: [10, 0, 6] }` |
| `heading.1` ... `heading.6` | `{ font_size: 22 }`, `{ font_size: 18 }`, `{ font_size: 15 }`, `{ font_size: 13 }`, `{ font_size: 12 }`, `{ font_size: 11 }` |
| `paragraph` | `{ margin: [0, 0, 8] }` |
| `code` | `{ font: "Courier" }` |
| `code.block` | `{ font_size: 9, margin: [2, 0, 8], box: { background_color: "f2f2f2", padding: 6 } }` |
| `code.inline` | `{}` |
| `quote` | `{ box: { margin: [2, 0, 8], padding: [4, 10], background_color: "f7f7f7" } }` |
| `admonition` | `{ box: { margin: [2, 0, 8], padding: [6, 10], background_color: "eef3fb" }, title_margin: [0, 0, 4] }` |
| `admonition.<kind>` | No defaults; any kind the parser accepts works (including hyphenated ones) |
| `list` | `{ item_spacing: 3, content_indentation: 18 }` |
| `definition_list` | `{ box: { margin: [0, 0, 8] }, definition_indent: 16 }` |
| `table` | `{ font_size: 10, cell_padding: 4, margin: [2, 0, 8] }` |
| `table.header` | `{}` |
| `table.caption` | `{ font_size: 9, margin: [0, 0, 8] }` |
| `figure.caption` | `{ font_size: 9, margin: [2, 0, 8], text_align: :center }` (panel captions too) |
| `figure.group` | `{ box: { margin: [2, 0, 8] }, column_gap: 18, min_column_width: 90 }` |
| `figure.group.caption` | `{ font_size: 9, margin: [4, 0, 0], text_align: :center }` |
| `footnote` | `{ font_size: 9, margin: [0, 0, 3] }` (endnote section entries) |
| `link` | `{ fill_color: "hp-blue" }` |
| `highlight` | `{ background_color: "fff3a3" }` |
| `image` | `{ margin: [2, 0, 8] }` |
| `math` | `{ font_size: 11, margin: [4, 0, 8], box: { padding: 4 } }` |
| `thematic_break` | `{ height: 2, margin: [8, 0, 8], background_color: "cccccc" }` |

## Supported constructs

Headings, paragraphs, all inline emphasis (strong / emphasis / bold-italic /
**underline** / **strikethrough** / **superscript** / **subscript** /
**highlight**), code, links, autolinks, soft & hard breaks, ordered / unordered
/ task lists (nested), **tables with header rows and full row / column spans**,
block quotes (with attribution), fenced code blocks, divs, admonitions,
definition lists, figures, thematic breaks, critic markup (insert → underline,
delete → strikethrough), **footnotes** (superscript `[n]` markers with the
bodies collected into a numbered endnote section at the first `::: footnotes`
directive outside any container, or else at the end - inline `^[..]` and
referenced `[^id]` alike), and **images** - both block and inline, embedded
from a local file path or a `data:` URI. Task-list checkboxes are drawn in the
list marker column, so item text and nested lists align like any other list. An
ordered list keeps its number there and draws the checkbox before the item text.
Its markers are drawn as written (`3.`, `b)`, `iv.`), also where the list continues
on another page.
A checkbox shows its own mark (`[x]`, `[/]`, `[?]`), and an item without one keeps
its list marker. Code blocks and line blocks keep their indentation.
A thematic break with the class `page-break` (`{.page-break}` on the line above
`***`) starts a new page and draws no bar; inside a container it draws nothing.

### Composite figures

A bare `::: figure` container is one figure of ordered panels:

```
{.columns-2}
::: figure
![one](a.png)
^ (a) One

![two](b.png)
^ (b) Two
:::
^ Figure #: Both samples
```

On a page that group is one float. Its panels, any content preserved between
them and the group caption are laid out as a single box a page break may not
enter, and each panel keeps its own caption the same way - so the caption that
numbers the figure never lands on the page after the panels it numbers. A
group too tall to fit a page splits instead of failing the render, with the
panels still in source order.

`.columns-N` on the attribute line is honored when the page is wide enough to
give every column `figure.group.min_column_width` points, and is otherwise
ignored in favor of a stack. Every panel is drawn either way: the hint decides
arrangement, never content.

An opener that carries a title or a label (`::: figure "T"`, `::: figure [g]`)
is deliberately NOT this construct - it stays a generic container and renders
as one.

In the 0.2 tree a panel is a captioned child: an image paragraph or a block
that carries a `caption` node, or a table.

### Math and diagrams (renderer callables)

PDF has no client-side renderer, so math and diagram fences are turned into
embedded raster images through callables you supply in `renderers:`. Each
returns image bytes (PNG/JPG) as a String - or a Hash `{ bytes:, width:,
height: }` (points) to control the drawn size, so high-DPI rasters embed
crisply at their intended dimensions. A missing renderer, or one that returns
anything else or raises, degrades that construct to its monospace source.

```ruby
Carve::Hexapdf.render(source, renderers: {
  # inline `$`x`$` and display `$$`x`$$` math:
  math: ->(tex, display) { my_tex_to_png(tex, display) },   # -> bytes | {bytes:, width:, height:} | nil
  # fenced ```mermaid / ```dot|graphviz / ```chart|vega:
  mermaid:  ->(src) { my_mermaid_to_png(src) },
  graphviz: ->(src) { my_dot_to_png(src) },
  chart:    ->(src) { my_chart_to_png(src) },
})
```

### Graceful degradation

The renderer never raises on an unsupported node - it degrades so a document
always produces a PDF:

- **Math / diagram** fences without a matching `renderers:` callable render
  their source in a monospace run.
- **Remote image URLs** (`http(s)://`) are shown as alt text - no network
  fetching. `data:` URIs and local files inside the [image roots](#images) are
  embedded.
- **Unreadable images** (SVG, WebP, a damaged file) draw their alt text, with a
  warning on stderr.
- **Blocks that fit on no page**, such as very deep nesting, are drawn as plain
  text, with a warning on stderr.
- **Code block titles** (```` ```js "app.js" ````) are not drawn. A caption
  (`^ app.js` after the block) is.
- **Raw HTML** blocks/inlines and **comments** are dropped.

## Development

Contributor setup, testing, and maintenance notes are in the [development guide](../docs/development.md).

## Licensing

This gem is **MIT** licensed. However, **HexaPDF is dual-licensed AGPL-3.0 /
commercial**. If you distribute software or offer it over a network while
depending on HexaPDF, you must comply with the AGPL (open-source your
application) or hold a
[HexaPDF commercial license](https://hexapdf.gettalong.org/#pricing). This gem
only bridges Carve to HexaPDF; your use of HexaPDF is governed by HexaPDF's own
terms.
