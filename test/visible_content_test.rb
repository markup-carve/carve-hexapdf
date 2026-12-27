# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "carve/hexapdf"

# Endnote numbers, highlights, and the titles and labels of openers.
class VisibleContentTest < Minitest::Test
  class Drawing < HexaPDF::Content::Processor
    attr_reader :strings, :fills, :alphas

    def initialize
      super
      @strings = []
      @fills = []
      @alphas = []
    end

    def show_text(str)
      @strings << decode_text(str)
    end
    alias show_text_with_positioning show_text

    def append_rectangle(left, bottom, width, height)
      corner = graphics_state.ctm.evaluate(left, bottom)
      @fills << [graphics_state.fill_color.components, *corner, width, height]
      @alphas << graphics_state.fill_alpha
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

  def test_a_raised_highlight_stays_below_the_line_above
    fills = highlights("ggg\\\n{=x{^hi^} y=}\n")
    assert_equal 3, fills.size
    assert_in_delta fills[0][2] + fills[0][4], fills[1][2] + fills[1][4], 4
  end

  def test_the_opacity_of_a_highlight_is_its_own
    link = { "link" => { fill_alpha: 0.0 } }
    assert_equal [1], draw("[hello](https://a.org){=hi=}\n", styles: link).alphas
    assert_equal [0.2], draw("{=hi=}\n", styles: { "highlight" => { background_alpha: 0.2 } }).alphas
  end

  def test_a_link_style_with_underlays_keeps_the_highlight
    drawn = 0
    styles = { "link" => { underlays: [->(*) { drawn += 1 }] } }
    assert_equal 1, highlights("{=[a](https://a.org)=}\n", styles: styles).size
    assert_equal 1, drawn
    counts = ["{=a=}\n", "{=[a](https://a.org)=}\n"].map do |source|
      drawn = 0
      draw(source, styles: { "base" => styles["link"] })
      drawn
    end
    assert_equal counts[0], counts[1]
    assert_equal ["a"], draw("[`a`](https://a.org)\n", styles: { "base" => { underlays: nil } }).strings
  end

  def page_strings(source, height)
    bytes = Carve::Hexapdf.render(source, page_size: [0, 0, 595, height])
    HexaPDF::Document.new(io: StringIO.new(bytes)).pages.map do |page|
      Drawing.new.tap { |drawing| page.process_contents(drawing) }.strings.map(&:strip)
    end
  end

  def test_an_endnote_number_stays_with_its_block
    assert_equal %w[1. One], page_strings("a[^a]\n\n[^a]: > One\n", 150).last
    assert_equal ["1.", "\u2022", "item"], page_strings("a[^a]\n\n[^a]: - item\n", 150).last
    assert_equal %w[1. body], page_strings("a[^a]\n\n[^a]: ::: toc\n    body\n    :::\n", 150).last
  end

  def test_a_directive_title_stays_with_its_body
    assert_equal [%w[hello], %w[Title body]], page_strings("hello\n\n::: toc \"Title\"\nbody\n:::\n", 125)
  end

  def test_an_endnote_that_starts_with_a_page_break
    assert_equal %w[end], page_strings("a[^a]\n\n[^a]: {.page-break}\n    ***\n\n    end\n", 842).last
  end

  def test_a_page_break_in_a_titled_directive
    page_break = "{.page-break}\n***\n"
    ['"T"', "[L]", ""].each do |opener|
      bytes = Carve::Hexapdf.render("::: toc #{opener}\na\n\n#{page_break}\nb\n:::\n")
      assert_equal 2, HexaPDF::Document.new(io: StringIO.new(bytes)).pages.count, opener
    end
  end

  def test_a_page_break_in_a_wrapper_the_renderer_does_not_know
    para = { type: "paragraph", children: [{ type: "text", value: "a" }] }
    wrapper = { type: "wrapper", children: [para, { type: "thematic_break", attrs: { classes: ["page-break"] } }, para] }
    title = [{ type: "text", value: "T" }]
    ast = { type: "document", children: [{ type: "directive", title: title, children: [wrapper] }] }
    assert_equal 2, HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render_ast(ast))).pages.count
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
    capture_io { drawn = strings("#{'> ' * 40}::: tabs \"Title\" [Label]\n#{'> ' * 40}body\n#{'> ' * 40}:::\n") }
    assert_equal %w[Title Label body], drawn.join.split
  end
end
