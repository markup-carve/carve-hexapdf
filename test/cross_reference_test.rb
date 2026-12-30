# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "carve/hexapdf"

# A resolved cross-reference draws the text of its target (C2-H-096), and what
# an extension or a leaf line holds reaches the page.
class CrossReferenceTest < Minitest::Test
  IMAGE = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAADElEQVR4nGNgIB0AAAA0AAF2Xq7DAAAAAElFTkSuQmCC"

  class Text < HexaPDF::Content::Processor
    attr_reader :text

    def initialize
      super
      @text = +""
    end

    def show_text(str)
      @text << decode_text(str)
    end
    alias show_text_with_positioning show_text
  end

  def text_of(bytes)
    processor = Text.new
    HexaPDF::Document.new(io: StringIO.new(bytes)).pages.each { |page| page.process_contents(processor) }
    processor.text
  end

  def drawn(source, **opts)
    text_of(Carve::Hexapdf.render(source, **opts))
  end

  def with_extension(source, name)
    drawn(source, include_root: "/", source_path: "/x.crv", extensions: [name])
  end

  def paragraph(*inlines)
    { type: "paragraph", children: inlines }
  end

  def tree(*blocks, **root)
    text_of(Carve::Hexapdf.render_ast({ type: "document", children: blocks, **root }))
  end

  def test_a_heading_gives_its_plain_text
    assert_includes drawn("{#p}\n= My *big* `plan`\n\nSee </#p>.\n"), "See My big plan."
    assert_includes drawn("See </#p>.\n\n{#p}\n= It's x <= 10[^1]\n\n[^1]: n\n"), "See It\u2019s x <= 10."
  end

  def test_a_numbered_caption_gives_its_label_and_number
    source = "{#l}\n```rb\nx\n```\n^ Listing #: Code\n\n{#t}\n| a |\n^ Table #: Data\n\n{#n}\n> q\n^ #\n\n" \
             "See </#l>, </#t> and </#n>.\n"
    assert_includes drawn(source), "See Listing 1, Table 1 and 1."
  end

  def test_a_label_draws_what_its_caption_draws
    assert_includes drawn("{#q}\n> q\n^ :fig: *Bild* #: Text\n\nSee </#q>.\n"), "See :fig: Bild 1."
  end

  def test_a_panel_gives_the_group_number_and_its_letter
    source = "{#g}\n::: figure\n{#a}\n![a](#{IMAGE})\n^ One\n\nplain\n\n{#b}\n| b |\n:::\n^ Figure #: Both\n\n" \
             "See </#b>, </#a> and </#g>.\n"
    assert_includes drawn(source), "See Figure 1b, Figure 1a and Figure 1."
  end

  def test_the_first_node_with_an_id_is_the_target
    heading = ->(text) { { type: "heading", level: 1, attrs: { id: "a" }, children: [{ type: "text", value: text }] } }
    xref = { type: "xref", key: "a", href: "#a" }
    assert_equal "OneTwoOne", tree(heading.("One"), heading.("Two"), paragraph(xref))
  end

  def test_a_captioned_diagram_that_an_extension_claims_is_a_target
    source = "{#m}\n```mermaid\ngraph\n```\n^ Figure #: Flow\n\nSee </#m>.\n"
    assert_includes with_extension(source, "carve.fencedRender.mermaid"), "See Figure 1."
  end

  def test_a_reference_past_the_text_budget_draws_its_key
    long = "x" * 600_000
    heading = { type: "heading", level: 1, attrs: { id: "a" }, children: [{ type: "text", value: long }] }
    references = Carve::Hexapdf::CrossReferences.new({ type: "document", children: [heading] })
    xref = { type: "xref", key: "k", href: "#a" }
    capture_io { assert_equal [600_000, 1], Array.new(2) { references.inlines(xref).sum { |node| node[:value].size } } }
  end

  def test_a_deep_heading_gives_its_text
    deep = 20_000.times.inject({ type: "text", value: "x" }) { |inner, _| { type: "span", children: [inner] } }
    heading = { type: "heading", attrs: { id: "a" }, children: [deep] }
    references = Carve::Hexapdf::CrossReferences.new({ type: "document", children: [heading] })
    assert_equal [{ type: "text", value: "x" }], references.inlines({ type: "xref", key: "a", href: "#a" })
  end

  def references(*heading, **root)
    target = { type: "heading", attrs: { id: "a" }, children: heading }
    Carve::Hexapdf::CrossReferences.new({ type: "document", children: [target], **root })
  end

  def test_parts_without_text_cost_no_run
    silent = Array.new(50) { { type: "xref", key: "a", href: "#a" } }
    parts = [{ type: "text", value: "X" }, *silent, { type: "strong", children: [{ type: "text", value: "Y" }] }]
    assert_equal [{ type: "text", value: "XY" }], references(*parts).inlines({ key: "a", href: "#a" })
  end

  def test_a_label_with_many_no_break_spaces_at_its_end_is_drawn
    source = "{#q}\n> q\n^ Figure#{'\\ ' * 20_000}#: T\n\n"
    label = Carve.parse(source)[:children].first
    index = Carve::Hexapdf::CrossReferences.new({ type: "document", children: [label] })
    assert_equal " 1", index.inlines({ key: "q", href: "#q" }).last[:value]
    assert_includes drawn("{#q}\n> q\n^ Figure\\ #: T\n\nSee </#q>.\n"), "See Figure  1."
  end

  def test_a_reference_is_one_link
    bytes = Carve::Hexapdf.render("{#a}\n= It's a\\ b's x\n\n</#a>\n")
    assert_equal 1, HexaPDF::Document.new(io: StringIO.new(bytes)).pages[0][:Annots].size
  end

  def test_the_budget_counts_html_and_is_reported_once
    index = references({ type: "text", value: "&" * 90_000 })
    texts = nil
    _, err = capture_io { texts = Array.new(5) { index.inlines({ key: "k", href: "#a" }).first[:value].size } }
    assert_equal [90_000, 90_000, 1, 1, 1], texts
    assert_equal 1, err.scan("derived-text-budget").size
  end

  def test_an_id_outside_the_drawn_fallback_is_no_target
    heading = ->(text) { { type: "heading", level: 1, attrs: { id: "a" }, children: [{ type: "text", value: text }] } }
    extension = { type: "block_extension", name: "x.y", children: [heading.("Hidden")], fallback: [heading.("Shown")] }
    assert_equal "ShownShown", tree(extension, paragraph({ type: "xref", key: "a", href: "#a" }))
  end

  def test_panels_share_the_label_of_their_group
    label = { type: "text", value: "L" * 1000 }
    caption = { type: "caption", children: [paragraph(label, { type: "caption_number", n: 1 })] }
    panels = Array.new(30) { |i| { type: "table", attrs: { id: "p#{i}" }, children: [] } }
    index = Carve::Hexapdf::CrossReferences.new({ type: "document", children: [{ type: "figure_group", children: panels, caption: caption }] })
    drawn = Array.new(30) { |i| index.inlines({ key: "k", href: "#p#{i}" }) }
    assert_equal 1, drawn.map { |nodes| nodes.first.object_id }.uniq.size
    assert_equal [" 1a", " 1z", " 1aa"], drawn.values_at(0, 25, 26).map { |nodes| nodes.last[:value] }
  end

  def test_the_tree_keeps_its_text
    ast = Carve.parse("= A *b* c\n\nSee </#A-b-c>.\n")
    copy = Marshal.load(Marshal.dump(ast))
    assert_includes text_of(Carve::Hexapdf.render_ast(ast)), "See A b c."
    assert_equal copy, ast
  end

  def test_a_no_break_space_counts_toward_the_budget
    index = references({ type: "non_breaking_space" }, { type: "text", value: "x" })
    assert_equal(-7, index.budget.then { |before| index.inlines({ key: "a", href: "#a" }) && index.budget - before })
  end

  def test_a_block_drawn_a_second_time_keeps_its_reference_text
    long = "word " * 120_000
    heading = { type: "heading", level: 1, attrs: { id: "a" }, children: [{ type: "text", value: long }] }
    renderer = Carve::Hexapdf::Renderer.new(HexaPDF::Composer.new)
    renderer.instance_variable_set(:@footnotes, [])
    renderer.instance_variable_set(:@footnote_numbers, {})
    index = Carve::Hexapdf::CrossReferences.new({ type: "document", children: [heading] })
    renderer.instance_variable_set(:@references, index)
    before = index.budget
    capture_io do
      renderer.draw({ type: "paragraph", children: [] }) do
        index.inlines({ key: "a", href: "#a" })
        raise HexaPDF::Error, "no room"
      end
    end
    assert_equal before, index.budget
  end

  def test_a_label_ends_without_white_space
    assert_includes drawn("{#q}\n> q\n^ Figure [^1] #: T\n\nSee </#q>.\n\n[^1]: n\n"), "See Figure 1."
  end

  def test_a_container_that_holds_a_captioned_code_block_is_no_panel
    source = "::: figure\n:::: details \"D\"\n```rb\nx\n```\n^ Code\n::::\n\n{#b}\n| b |\n:::\n^ Figure #: Both\n\nSee </#b>.\n"
    assert_includes with_extension(source, "carve.details"), "See Figure 1a."
  end

  def test_an_extension_in_a_heading_gives_the_text_of_its_children
    source = "{#a}\n= My :wiki[foo] page\n\nSee </#a>.\n"
    html = Carve.render_with_host(source, options: { extensions: ["carve.wiki"] })["html"]
    assert_includes html, '<a href="#a">My  page</a>'
    assert_includes with_extension(source, "carve.wiki"), "See My  page."
  end

  def test_an_extension_draws_its_fallback_with_resolved_references
    source = "{#a}\n= Head\n\n:spoiler[see </#a> and [text][r]]\n\n[r]: https://a.org\n"
    assert_equal "Headsee Head and text", with_extension(source, "carve.spoiler")
  end

  def test_a_leaf_extension_draws_every_inline_of_its_label
    assert_equal ":smile:", drawn("::embed[:smile:]\n")
    assert_equal "lit", drawn("::embed[!`lit`]\n")
    assert_equal "HeadHead", drawn("::embed[</#a>]\n\n{#a}\n= Head\n")
  end

  def test_a_mention_draws_its_label
    assert_equal "Joe Doe", tree(paragraph({ type: "mention", kind: "user", target: "joe", label: "Joe Doe" }))
  end

  def test_a_citation_definition_draws_nothing
    definition = { type: "citation_definition", key: "k", namespace: "citation", children: [{ type: "text", value: "Entry" }] }
    assert_equal "P", tree(definition, paragraph({ type: "text", value: "P" }))
  end
end
