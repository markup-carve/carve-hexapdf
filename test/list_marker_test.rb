# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "carve/hexapdf"

class ListMarkerTest < Minitest::Test
  def pages(source)
    HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render(source))).pages.map do |page|
      page.contents.scan(/\((?:[^()\\]|\\.)*\)/).map { |s| s[1..-2].gsub(/\\(.)/, '\1') }
    end
  end

  def strings(source)
    pages(source).flatten
  end

  def items(marker, count)
    "#{marker} item\n" * count
  end

  def test_a_marker_is_drawn_as_written
    {
      "iv. four\nv. five\n" => %w[iv. four v. five],
      "a) one\nb) two\n" => %w[a) one b) two],
      "iv) four\n" => %w[iv) four],
      "3) three\n4) four\n" => %w[3) three 4) four],
      "B) two\nC) three\n" => %w[B) two C) three],
      "IX) nine\nX) ten\n" => %w[IX) nine X) ten],
      "0. zero\n1. one\n" => %w[0. zero 1. one],
    }.each { |source, expected| assert_equal expected, strings(source), source }
  end

  def test_a_nested_list_keeps_its_own_style
    assert_equal %w[1. outer a) inner ii. deep 2. next],
                 strings("1. outer\n\n   a) inner\n\n      ii. deep\n\n2. next\n")
  end

  def test_letters_and_roman_numbers_past_their_range
    assert_equal %w[z. aa. ab.], strings(items("z.", 3)) - ["item"]
    assert_equal %w[mmmcmxcix. 4000.], strings(items("mmmcmxcix.", 2)) - ["item"]
    list = { type: "list", marker: { kind: "ordered", style: "a", delimiter: ".", start: 0 },
             children: Array.new(2) { { type: "list_item", children: [{ type: "paragraph", children: [{ type: "text", value: "item" }] }] } } }
    bytes = Carve::Hexapdf.render_ast({ type: "document", children: [list] })
    assert_equal %w[0. a.], HexaPDF::Document.new(io: StringIO.new(bytes)).pages[0].contents.scan(/\((\w+\.)\)/).flatten
  end

  def test_a_list_counts_on_in_its_style_on_the_next_page
    all = pages(items("i)", 90))
    assert_operator all.size, :>, 1
    markers = all.flatten.each_slice(2).map(&:first)
    assert_equal ["i)", "ii)", "iii)", "iv)"], markers.first(4)
    assert_equal ["lxxxix)", "xc)"], markers.last(2)
    assert_equal 90, markers.uniq.size
  end

  def test_an_item_split_between_pages_does_not_shift_the_next_marker
    long = "word " * 1500
    assert_equal %w[c) d) e)], strings("c) #{long}\nd) two\ne) three\n").grep(/\A.\)\z/)
  end

  # The widest marker is not the last one: xxxviii. comes before xl.
  def test_the_widest_marker_stays_on_one_line
    drawn = strings(items("xxxviii.", 3))
    assert_equal %w[xxxviii. item xxxix. item xl. item], drawn
    assert_includes strings(items("dccclxxx.", 9)), "dccclxxxviii."
  end
end
