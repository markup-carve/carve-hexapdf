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
    assert_equal [600_000, 1], Array.new(2) { references.inlines(xref).sum { |node| node[:value].size } }
  end

  def test_a_deep_heading_gives_its_text
    deep = 20_000.times.inject({ type: "text", value: "x" }) { |inner, _| { type: "span", children: [inner] } }
    heading = { type: "heading", attrs: { id: "a" }, children: [deep] }
    references = Carve::Hexapdf::CrossReferences.new({ type: "document", children: [heading] })
    assert_equal [{ type: "text", value: "x" }], references.inlines({ type: "xref", key: "a", href: "#a" })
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
