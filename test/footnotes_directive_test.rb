# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "tmpdir"
require "carve/hexapdf"

class FootnotesDirectiveTest < Minitest::Test
  NOTES = "[^a]: NoteA\n\n[^b]: NoteB\n"
  HERE = "::: footnotes\n:::\n"

  def pages(source = nil, ast: nil, **opts)
    bytes = nil
    _, @err = capture_io { bytes = ast ? Carve::Hexapdf.render_ast(ast) : Carve::Hexapdf.render(source, **opts) }
    document(bytes).pages.map { |page| page.contents.scan(/\(((?:[^()\\]|\\.)*)\)/).join(" ").squeeze(" ") }
  end

  def document(bytes)
    HexaPDF::Document.new(io: StringIO.new(bytes))
  end

  def text(...)
    pages(...).join(" ")
  end

  def test_the_notes_stand_at_the_directive
    assert_equal "A [1] . 1. NoteA After", text("A[^a].\n\n#{HERE}\n= After\n\n#{NOTES}")
  end

  def test_the_notes_go_to_the_end_without_a_directive
    assert_equal "A [1] . After 1. NoteA", text("A[^a].\n\n= After\n\n#{NOTES}")
  end

  def test_later_and_nested_notes_are_printed_at_the_directive_too
    source = "A[^a].\n\n#{HERE}\nLater[^b], again[^a] and^[Inline].\n\n[^a]: NoteA[^c]\n\n[^b]: NoteB\n\n[^c]: NoteC\n"
    assert_equal "A [1] . 1. NoteA [4] 2. NoteB 3. Inline 4. NoteC Later [2] , again [1] and [3] .", text(source)
  end

  def test_equal_inline_notes_stay_two_notes
    assert_equal "1. Same 2. Same A [1] B [2]", text("#{HERE}\nA^[Same] B^[Same]\n")
  end

  def test_only_the_first_directive_prints_the_notes
    assert_equal "A [1] 1. NoteA 2. NoteB B [2] End", text("A[^a]\n\n#{HERE}\nB[^b]\n\n#{HERE}\nEnd\n\n#{NOTES}")
  end

  def test_a_directive_inside_a_container_prints_nothing
    ["> ::: footnotes\n> :::\n", ":::: aside\n#{HERE}::::\n", "- ::: footnotes\n  :::\n"].each do |inner|
      assert_match(/After 1\. NoteA\z/, text("A[^a]\n\n#{inner}\nAfter\n\n#{NOTES}"), inner)
    end
  end

  def test_a_directive_without_notes_draws_its_title_and_body
    assert_equal "A Notes Body B", text("A\n\n::: footnotes \"Notes\"\nBody\n:::\n\nB\n\n#{NOTES}")
  end

  def test_the_body_comes_before_the_title_and_the_notes
    assert_equal "A [1] Body [2] Notes 1. NoteA 2. NoteB B",
                 text("A[^a]\n\n::: footnotes \"Notes\"\nBody[^b]\n:::\n\nB\n\n#{NOTES}")
  end

  # The page has room for the title alone after 41 or 42 of these paragraphs.
  def test_the_title_stays_with_the_first_note
    (38..45).each do |count|
      drawn = pages("A[^a]\n\n#{"Line\n\n" * count}::: footnotes \"Notes\"\n:::\n\n#{NOTES}")
      assert_includes drawn.find { |page| page.include?("Notes") }, "NoteA", count
    end
  end

  def test_the_separator_and_the_link_target_stay_with_the_first_note
    (38..45).each do |count|
      doc = document(Carve::Hexapdf.render("A[^a] [see](#notes)\n\n#{"Line\n\n" * count}{#notes}\n#{HERE}\n#{NOTES}"))
      note = doc.pages.find { |page| page.contents.include?("NoteA") }
      assert_equal note, doc.destinations["notes"][0], count
    end
  end

  # The first note alone is longer than a page, but not its first paragraph.
  def test_the_title_stays_with_the_start_of_a_long_note
    long = "[^a]: NoteA\n#{"\n  More\n" * 60}"
    (38..45).each do |count|
      drawn = pages("A[^a]\n\n#{"Line\n\n" * count}::: footnotes \"Notes\"\n:::\n\n#{long}")
      assert_includes drawn.find { |page| page.include?("Notes") }, "NoteA", count
      assert_equal 60, drawn.join.scan("More").size
    end
  end

  def test_a_long_first_note_starts_below_the_text
    drawn = pages("A[^a]\n\n#{"Line\n\n" * 20}#{HERE}\n[^a]: NoteA #{"word " * 1500}\n")
    assert_includes drawn[0], "NoteA"
    assert_includes drawn[1], "word"
  end

  def test_a_note_used_only_in_a_note_is_printed
    source = "A[^a]\n\n[^a]: NoteA[^c] and^[Inline]\n\n[^c]: NoteC\n"
    assert_equal "A [1] 1. NoteA [2] and [3] 2. NoteC 3. Inline", text(source)
    assert_equal "A [1] 1. NoteA [2] and [3] 2. NoteC 3. Inline", text("#{source}\n#{HERE}")
  end

  def test_the_separator_keeps_its_gap_to_the_text
    rules, notes = [HERE, ""].map do |here|
      page = document(Carve::Hexapdf.render("A[^a]\n\n#{here}\n#{NOTES}")).pages[0]
      [page.contents.scan(/([\d.]+) ([\d.]+) [\d.]+ [\d.]+ re/).first, baselines(page).last]
    end.transpose
    refute_nil rules[0]
    assert_equal rules[1], rules[0]
    assert_in_delta notes[1], notes[0], 0.01
  end

  def test_the_directive_of_an_included_file_prints_the_notes
    Dir.mktmpdir do |dir|
      File.write("#{dir}/child.crv", "Child[^b]\n\n#{HERE}\n[^b]: NoteB\n")
      File.write("#{dir}/main.crv", "A[^a]\n\n{{ child.crv }}\n\nAfter\n\n[^a]: NoteA\n")
      drawn = document(Carve::Hexapdf.render_from_file("#{dir}/main.crv")).pages[0].contents.scan(/\(([^)]*)/).join(" ")
      assert_equal "A [1] Child [2] 1. NoteA 2. NoteB After", drawn
    end
  end

  def test_a_link_to_the_directive_jumps_to_the_notes
    bytes = Carve::Hexapdf.render("A[^a] [see](#notes)\n\n{#notes}\n#{HERE}\n#{NOTES}")
    doc = document(bytes)
    assert_equal ["notes"], doc.pages[0][:Annots].map { |annot| annot[:Dest] }
    assert doc.destinations["notes"]
  end

  def test_the_notes_survive_the_plain_text_fallback
    drawn = text("A[^a] B^[Inline]\n\n#{HERE}\nAfter\n\n#{NOTES}", styles: { "footnote" => { font_size: 900 } })
    assert_includes @err, "carve-hexapdf: directive drawn as plain text"
    assert_match(/NoteAInline After/, drawn)
  end

  def test_a_block_drawn_as_plain_text_keeps_its_note_numbers
    drawn = text("#{HERE}\n#{'> ' * 40}Deep^[Inline]\n\nAfter[^a]\n\n#{NOTES}")
    assert_includes @err, "block_quote drawn as plain text"
    assert_match(/\A1\. Inline 2\. NoteA Deep\[1\] After \[2\]\z/, drawn)
  end

  def test_text_after_a_last_note_of_code_keeps_a_gap
    page = document(Carve::Hexapdf.render("A[^a]\n\n#{HERE}\nAfter\n\n[^a]: ```\n  NoteA\n  ```\n")).pages[0]
    note, after = baselines(page).last(2)
    assert_operator note - after, :>, 20
  end

  # The rule and the note fit in the last lines of the page.
  def test_the_notes_use_the_room_that_is_left
    drawn = pages("A[^a]\n\n#{"Line\n\n" * 40}#{HERE}\n[^a]: NoteA\n")
    assert_equal 1, drawn.size
  end

  def test_the_notes_find_room_beside_and_below_a_float
    Dir.mktmpdir do |dir|
      File.binwrite("#{dir}/a.png", ["89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d4944415478da6364f8cf500f000386018" \
                                     "05a347d6b0000000049454e44ae426082"].pack("H*"))
      File.write("#{dir}/a.crv", "A[^a]\n\n![x](a.png)\n\n#{HERE}\n[^a]: NoteA\n")
      bytes = Carve::Hexapdf.render_from_file("#{dir}/a.crv", styles: { "image" => { position: :float, width: 505, height: 60 } })
      assert_equal 1, document(bytes).pages.count
    end
  end

  def test_text_after_the_notes_keeps_a_gap
    page = document(Carve::Hexapdf.render("A[^a]\n\n#{HERE}\nAfter\n\n#{NOTES}")).pages[0]
    note, after = baselines(page).last(2)
    assert_operator note - after, :>, 14
  end

  def baselines(page)
    processor = HexaPDF::Content::Processor.new
    rows = []
    processor.define_singleton_method(:show_text) { |str| rows << decode_text_with_positioning(str)[0].lower_left[1] }
    processor.define_singleton_method(:show_text_with_positioning) { |arr| rows << decode_text_with_positioning(arr)[0].lower_left[1] }
    page.process_contents(processor)
    rows
  end
end
