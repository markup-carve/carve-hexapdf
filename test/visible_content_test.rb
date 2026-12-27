# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "carve/hexapdf"

# Endnote numbers, highlights, and the titles and labels of openers.
class VisibleContentTest < Minitest::Test
  class Drawing < HexaPDF::Content::Processor
    attr_reader :strings, :fills

    def initialize
      super
      @strings = []
      @fills = []
    end

    def show_text(str)
      @strings << decode_text(str)
    end
    alias show_text_with_positioning show_text

    def append_rectangle(left, bottom, width, height)
      corner = graphics_state.ctm.evaluate(left, bottom)
      @fills << [graphics_state.fill_color.components, *corner, width, height]
    end
  end

  def draw(source, **opts)
    drawing = Drawing.new
    bytes = Carve::Hexapdf.render(source, **opts)
    HexaPDF::Document.new(io: StringIO.new(bytes)).pages.each { |page| page.process_contents(drawing) }
    drawing
  end

  def strings(source)
    draw(source).strings
  end

  def highlights(source, **opts)
    draw(source, **opts).fills
  end

  def test_an_endnote_that_starts_with_a_block_has_its_number
    drawn = strings("a[^a] b[^b] c[^c].\n\n[^a]: > One\n\n[^b]: Two\n\n[^c]: - item\n")
    assert_equal ["1.", "One", "2. Two", "3.", "item"], drawn.last(6) - ["\u2022"]
  end

  def test_a_highlight_has_a_background
    ((r, g, b), left, bottom, width, height), *rest = highlights("a {=hi=} b\n")
    assert_empty rest
    assert_equal %w[ff f3 a3], [r, g, b].map { |part| format("%02x", (part * 255).round) }
    assert_in_delta 51.94, left, 0.1
    assert_in_delta 7.78, width, 0.1
    assert_operator height, :>, 8
    assert_operator bottom, :<, 788
  end

  def test_highlight_color_sets_the_background
    assert_equal [1.0, 0.0, 0.0], highlights("a {=hi=} b\n", highlight_color: "ff0000").first.first
    assert_equal [0.0, 0.0, 1.0], highlights("{=hi=}\n", styles: { "highlight" => { background_color: "0000ff" } }).first.first
  end

  def test_a_highlight_keeps_the_styles_and_targets_inside_it
    source = "[go](#t) {=a [*b*]{#t} `c` [d](https://a.org)=}\n"
    assert_equal 6, highlights(source).size
    doc = HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render(source)))
    assert_equal ["t", "https://a.org"], doc.pages[0][:Annots].map { |annot| annot[:Dest] || annot[:A][:URI] }
  end

  def test_labels_and_titles_are_drawn_before_the_body
    assert_equal %w[A First], strings("::: tabs [A]\nFirst\n:::\n")
    assert_equal %w[T A First], strings("::: tabs \"T\" [A]\nFirst\n:::\n")
    assert_equal %w[Tip Choc x], strings("::: tip [Choc]\nx\n:::\n")
    assert_equal %w[T Choc x], strings("::: tip \"T\" [Choc]\nx\n:::\n")
    assert_equal %w[Contents], strings("::: toc \"Contents\"\n:::\n")
    assert_equal %w[Contents L], strings("::: toc \"Contents\" [L]\n:::\n")
  end

  def test_a_label_survives_the_plain_text_fallback
    drawn = nil
    capture_io { drawn = strings("#{'> ' * 40}::: tabs [Label]\n#{'> ' * 40}body\n#{'> ' * 40}:::\n") }
    assert_includes drawn.join, "Label"
    assert_includes drawn.join, "body"
  end
end
