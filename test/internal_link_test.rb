# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "carve/hexapdf"

# A `#id` link is a jump inside the PDF, to the page and place of its target.
class InternalLinkTest < Minitest::Test
  PNG = "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAADElEQVR4nGNgIB0AAAA0AAF2Xq7DAAAAAElFTkSuQmCC"
  FILLER = "Filler paragraph.\n\n" * 80

  def draw(source, **opts)
    bytes = nil
    capture_io { bytes = Carve::Hexapdf.render(source, **opts) }
    HexaPDF::Document.new(io: StringIO.new(bytes))
  end

  def links(doc)
    doc.pages.flat_map { |page| page[:Annots].to_a }.map { |annot| annot[:Dest] || annot[:A][:URI] }
  end

  # The page number and top coordinate a named destination leads to.
  def place(doc, name)
    dest = doc.destinations[name]
    [doc.pages.to_a.index(doc.deref(dest[0])) + 1, dest[3]] if dest
  end

  def test_the_example_of_the_issue_jumps_to_the_heading
    doc = draw("{#x}\n# Title\n\n[go](#x)\n")
    assert_equal ["x"], links(doc)
    page, top = place(doc, "x")
    assert_equal 1, page
    assert_operator top, :>, 750
  end

  def test_a_cross_reference_leads_to_the_page_of_its_heading
    doc = draw("See </#Far>.\n\n#{FILLER}# Far\n\nText.\n")
    assert_equal ["Far"], links(doc)
    assert_equal doc.pages.count, place(doc, "Far").first
    assert_operator doc.pages.count, :>, 1
  end

  def test_every_kind_of_block_can_be_a_target
    image = "![a](data:image/png;base64,#{PNG})"
    {
      "paragraph" => "{#t}\nText.\n", "quote" => "{#t}\n> Text.\n", "list" => "{#t}\n- Text.\n",
      "note" => "{#t}\n::: note\nText.\n:::\n", "div" => "{#t}\n::: box\nText.\n:::\n",
      "code" => "{#t}\n```\ncode\n```\n", "table" => "{#t}\n|= a |\n| b |\n", "rule" => "{#t}\n***\n",
      "image" => "{#t}\n#{image}\n", "caption" => "{#t}\n#{image}\n^ Cap\n", "lost image" => "{#t}\n![a](gone.png)\n",
      "math" => "{#t}\n$$`x`\n", "span" => "A [word]{#t}.\n", "nested" => "> - > {#t}\n>   > Text.\n",
      "line block" => "{#t}\n::: |\na\nb\n:::\n"
    }.each do |name, block|
      doc = draw("[go](#t)\n\n#{FILLER}#{block}")
      assert_equal ["t"], links(doc), name
      assert_equal 2, place(doc, "t")&.first, name
    end
  end

  def test_a_fragment_without_a_target_is_text
    doc = draw("# Title\n\n[go](#gone) and [top](#).\n")
    assert_empty links(doc)
    assert_includes doc.pages[0].contents, "go"
  end

  # A raw HTML block is in the tree and draws nothing.
  def test_a_target_that_draws_nothing_leaves_no_dead_link
    doc = draw("[go](#t) [out](https://example.com)\n\n{#t}\n```=html\n<b>x</b>\n```\n")
    assert_equal ["https://example.com"], links(doc)
    assert_equal draw("go [out](https://example.com)\n").pages[0].contents, doc.pages[0].contents
  end

  def test_targets_in_footnotes_and_figure_groups_are_placed
    note = draw("[go](#t) a[^1]\n\n[^1]: {#t}\n    Note.\n")
    group = draw("[go](#t)\n\n::: figure\n{#t}\n|= a |\n| b |\n^ (a) One\n\n^ Group\n:::\n")
    [note, group].each do |doc|
      assert_equal ["t"], links(doc)
      assert place(doc, "t")
    end
  end

  def test_an_id_outside_ascii_is_found
    doc = draw("# Größe\n\n[a](#Gr%C3%B6%C3%9Fe) </#Größe>\n")
    assert_equal 2, links(doc).size
    links(doc).each { |name| assert place(doc, name), name.inspect }
  end

  def test_a_document_without_internal_links_gets_no_destinations
    doc = draw("# Title\n\n[out](https://example.com/#x)\n")
    assert_equal ["https://example.com/#x"], links(doc)
    refute doc.catalog.key?(:Names)
  end

  def test_a_repeated_table_header_keeps_its_first_place
    rows = "| b |\n" * 120
    doc = draw("[go](#t)\n\n|= [a]{#t} |\n#{rows}")
    assert_operator doc.pages.count, :>, 1
    assert_equal 1, place(doc, "t").first
  end
end
