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

  def draw(source)
    HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render(source)))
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
