# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "timeout"
require "carve/hexapdf"

# Indentation, line ends, task marks and no-break spaces are content.
class AuthoredTextTest < Minitest::Test
  class Lines < HexaPDF::Content::Processor
    attr_reader :strings

    def initialize
      super
      @strings = []
    end

    def show_text(str)
      boxes = decode_text_with_positioning(str)
      @strings << [boxes.string.tr("\u00A0", " "), *boxes.lower_left]
    end
    alias show_text_with_positioning show_text
  end

  # [string, x, y] of everything drawn.
  def strings(source)
    bytes = Timeout.timeout(20) { Carve::Hexapdf.render(source) }
    HexaPDF::Document.new(io: StringIO.new(bytes)).pages.flat_map do |page|
      processor = Lines.new
      page.process_contents(processor)
      processor.strings
    end
  end

  def lines(source)
    strings(source).chunk_while { |a, b| (a[2] - b[2]).abs < 1 }.map { |line| line.map(&:first).join }
  end

  def test_a_code_block_keeps_its_indentation
    assert_equal ["if ok:", "    act()", "end()"], lines("```python\nif ok:\n    act()\nend()\n```\n")
  end

  def test_a_leading_tab_in_code_advances_to_the_next_tab_stop
    assert_equal ["a", "        b", "        c", "          d"], lines("```\na\n\tb\n  \tc\n\t  d\n```\n")
  end

  def test_code_indented_past_the_line_end_is_drawn
    assert_equal %w[a call(b) c], lines("```\na\n#{' ' * 200}call(b)\nc\n```\n").map(&:strip).reject(&:empty?)
  end

  def test_a_long_word_keeps_its_indentation
    drawn = lines("```\nx\n    #{'a' * 90}\n    #{'b' * 300}\n```\n")
    assert_equal ["x", "    a", "a", "    b", "b"], drawn.map(&:squeeze).map { |l| l.sub(/\A +/, "    ") }.chunk_while { |a, b| a == b }.map(&:first)
    assert_equal [90, 300], %w[a b].map { |letter| drawn.join.count(letter) }
  end

  def test_a_code_block_without_a_box
    bytes = Carve::Hexapdf.render("```\n  a\n```\n", styles: { "code.block" => { box: nil } })
    assert_operator bytes.bytesize, :>, 0
  end

  def test_a_list_number_stays_on_one_line
    assert_equal ["99.[ ] a", "100.[x] b"], lines("99. [ ] a\n100. [x] b\n")
    assert_equal ["10000.a", "10001.b"], lines("10000. a\n10001. b\n")
  end

  def test_a_task_shows_its_own_mark
    assert_equal ["[ ]a", "[x]b", "[x]c", "[_]d", "[/]e", "[!]f", "[-]g", "[>]h", "[?]i"],
                 lines("- [ ] a\n- [x] b\n- [X] c\n- [_] d\n- [/] e\n- [!] f\n- [-] g\n- [>] h\n- [?] i\n")
  end

  def test_an_ordered_task_keeps_its_number
    assert_equal ["3.[/] Pending", "4.[x] Done", "5.Plain"], lines("3. [/] Pending\n4. [x] Done\n5. Plain\n")
  end

  def test_an_ordered_task_that_starts_with_no_paragraph
    assert_equal ["1.[x]", "Head"], lines("1. [x] # Head\n")
    item = { type: "list_item", task: { mark: "/" }, children: [{ type: "code_block", value: "code\n" }] }
    list = { type: "list", marker: { kind: "ordered", style: "1", delimiter: "." }, children: [item] }
    content = HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render_ast({ type: "document", children: [list] }))).pages[0].contents
    %w[1. [/] code].each { |word| assert_includes content, word }
  end

  def test_an_item_without_a_task_keeps_its_bullet
    bullet = strings("- a\n").first
    drawn = strings("- a\n- [x] b\n")
    assert_equal bullet, drawn.first
    assert_equal "[x]", drawn[2].first
  end

  def test_task_marks_survive_a_page_split
    source = (1..200).map { |n| n.even? ? "- [/] i#{n}\n" : "- i#{n}\n" }.join
    lines(source).each { |line| assert_match(line[/\d+\z/].to_i.even? ? /\A\[\/\]i/ : /\A\u2022i/, line) }
  end

  def test_an_escaped_space_is_drawn_and_never_breaks
    assert_equal ["10 kg"], lines("10\\ kg\n")
    filler = "x" * 98
    assert_equal [filler, "10 kg"], lines("#{filler} 10\\ kg\n")
  end

  def test_a_chain_of_no_break_spaces_longer_than_the_line_is_drawn
    drawn = lines("#{(1..200).map { |n| "w#{n}" }.join('\\ ')}\n")
    assert_equal (1..200).map { |n| "w#{n}" }, drawn.join(" ").split
  end

  def test_a_line_block_draws_every_inline
    assert_equal [":smile:", "[1]", "1. note"], lines("::: |\n:smile:\n[^a]\n:::\n\n[^a]: note\n")
  end

  def test_a_line_block_keeps_indentation_and_stanzas
    drawn = strings("::: |\none\n  *two*\n\tthree\n\nfour\n:::\n")
    assert_equal ["one", "  ", "two", "    three", "four"], drawn.map(&:first)
    one, two, _, three, four = drawn.map(&:last)
    assert_in_delta one - two, two - three, 1
    assert_operator three - four, :>, one - two + 5
  end

  def test_a_line_with_only_a_hard_break_is_one_empty_line
    ys = strings("::: |\na\n\\\nb\nc\n:::\n").reject { |string, *| string.strip.empty? }.map(&:last)
    assert_in_delta 2 * (ys[1] - ys[2]), ys[0] - ys[1], 1
  end

  def test_an_empty_line_at_the_end_of_a_stanza_keeps_its_height
    gaps = ["a", "a\n\\"].map do |stanza|
      ys = strings("::: |\n#{stanza}\n\nb\nc\n:::\n").reject { |string, *| string.strip.empty? }.map(&:last)
      (ys[0] - ys[1]) / (ys[1] - ys[2])
    end
    assert_in_delta 1, gaps[1] - gaps[0], 0.1
  end

  def test_a_split_word_is_complete_across_pages
    source = "```\n#{"    #{'a' * 90}bcd\n" * 70}```\n"
    pages = HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render(source))).pages.count
    assert_equal 2, pages
    drawn = lines(source).join
    assert_equal [6300, 70, 70, 70], %w[a b c d].map { |letter| drawn.count(letter) }
  end
end
