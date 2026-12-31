# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "carve/hexapdf"

# Column widths, the repeated header and rows as link targets.
class TableLayoutTest < Minitest::Test
  class Positions < HexaPDF::Content::Processor
    attr_reader :strings

    def initialize
      super
      @strings = []
    end

    def show_text(str)
      boxes = decode_text_with_positioning(str)
      @strings << [boxes.string, *boxes.lower_left]
    end
    alias show_text_with_positioning show_text
  end

  def draw(source, **opts)
    HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render(source, **opts)))
  end

  # The strings of each page as [string, x, y].
  def pages(doc)
    doc.pages.map do |page|
      processor = Positions.new
      page.process_contents(processor)
      processor.strings
    end
  end

  # The start of each column as a share of the table width.
  def starts(source)
    drawn = pages(draw(source)).first
    drawn.map { |_, x, _| ((x - drawn.first[1]) / 504.3).round(2) }
  end

  def test_the_header_is_drawn_on_every_page
    drawn = pages(draw("|= Name |= Value |\n#{"| item | 42 |\n" * 90}"))
    assert_operator drawn.size, :>, 2
    drawn.each { |strings| assert_equal %w[Name Value item 42], strings.first(4).map(&:first) }
    assert_equal 90, drawn.flatten(1).count { |string, *| string == "item" }
  end

  def test_the_header_stays_in_its_row_below_other_content
    drawn = pages(draw("# Report\n\nIntro.\n\n|= Name |= Value |\n#{"| item | 42 |\n" * 90}"))
    assert_operator drawn.size, :>, 2
    drawn.each do |strings|
      _, x, y = strings.find { |string, *| string == "Name" }
      _, item_x, item_y = strings.find { |string, *| string == "item" }
      row = strings.select { |string, *| string == "item" }.map(&:last).each_cons(2).map { |a, b| a - b }.first
      assert_in_delta item_x, x, 0.1
      assert_in_delta row, y - item_y, 1
    end
  end

  def test_a_footnote_in_a_repeated_header_is_numbered_once
    drawn = pages(draw("Intro.\n\n|= Name[^n] |\n#{"| item |\n" * 90}\nAfter[^m].\n\n[^n]: First\n\n[^m]: Second\n"))
    headers = drawn.map { |strings| strings.map(&:first).join[/Name(.*?)item/, 1] }.compact
    assert_operator headers.size, :>, 2
    assert_equal 1, headers.uniq.size
    assert_includes headers.first, "1"
    assert_match(/After.*2/, drawn.last.map(&:first).join)
  end

  def test_a_header_cell_that_spans_columns_repeats_with_its_span
    drawn = pages(draw("|= Wide |= < |= Last |\n#{"| a | b | c |\n" * 40}"))
    assert_equal drawn[0].first(2), drawn[1].first(2)
  end

  def test_widths_set_the_columns
    assert_equal [0, 0.2], starts("{widths=\"20,80\"}\n| A | B |\n")
    assert_equal [0, 0.8], starts("{widths=\"80,20\"}\n|= A |= B |\n")
    assert_equal [0, 0.5], starts("| A | B |\n")
  end

  def test_columns_without_a_width_share_the_rest
    assert_equal [0, 0.5, 0.75], starts("{widths=\"50\"}\n| A | B | C |\n")
  end

  def test_widths_beyond_the_table_and_too_narrow_ones_keep_the_table
    [%w[90 90], %w[0.1 99], %w[60 60], %w[100], %w[5 5 90]].each do |widths|
      drawn = pages(draw("{widths=\"#{widths.join(',')}\"}\n| A | B | C |\n")).first
      assert_equal %w[A B C], drawn.map(&:first), widths.join(",")
      assert_equal 1, drawn.map(&:last).uniq.size
    end
  end

  def test_a_column_shrunk_for_another_keeps_the_least_width
    xs = starts("{widths=\"1,1,1,1,7,89\"}\n| W | W | W | W | W | W |\n")
    assert_equal [0.07] * 5, xs.each_cons(2).map { |a, b| (b - a).round(2) }
  end

  def test_widths_without_room_for_the_content_are_ignored
    source = "{widths=\"5,95\"}\n| i^[n] | B |\n| W | C |\n"
    narrow = nil
    _, err = capture_io { narrow = pages(draw(source, page_size: :A5)) }
    assert_equal pages(draw(source.lines.drop(1).join, page_size: :A5)), narrow
    refute_includes err, "plain text"
  end

  def test_cells_of_fixed_height_ignore_the_widths
    source = "{widths=\"10,90\"}\n| First | Second |\n| word word word word | C |\n"
    styles = { "table" => { height: 20 } }
    assert_equal pages(draw(source.lines.drop(1).join, styles: styles)), pages(draw(source, styles: styles))
  end

  def test_a_block_that_fails_while_it_is_drawn_is_not_drawn_again
    paragraph = ->(text) { { type: "paragraph", children: [{ type: "text", value: text }] } }
    table = Carve.parse("{widths=\"20,80\"}\n| First | Second |\n")[:children].first
    ast = { type: "document", children: [{ type: "div", children: [table, paragraph.("word " * 60)] }] }
    drawn = nil
    capture_io do
      bytes = Carve::Hexapdf.render_ast(ast, styles: { "paragraph" => { width: 100, height: 20 } })
      drawn = pages(HexaPDF::Document.new(io: StringIO.new(bytes))).flatten(1)
    end
    assert_equal 1, drawn.count { |string, *| string == "Second" }
  end

  def test_a_row_is_a_link_target
    doc = draw("[see](#row) [head](#head)\n\n#{"Filler.\n\n" * 60}|= H |= I |{#head}\n| A | B |\n| C | D |{#row}\n")
    assert_equal %w[row head], doc.pages[0][:Annots].map { |annot| annot[:Dest] }
    tops = pages(doc)[1].to_h { |string, _, y| [string, y] }
    { "row" => "C", "head" => "H" }.each do |id, cell|
      page, _, _, top, = doc.destinations[id].map { |item| doc.deref(item) }
      assert_same doc.pages[1], page
      assert_in_delta tops[cell], top, 15
      assert_operator top, :>, tops[cell]
    end
  end
end
