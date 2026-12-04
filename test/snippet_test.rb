# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "carve/hexapdf"

# Named snippets (C2-B-236, C2-I-128): the copy of a use exists only in the
# render view, and a definition renders nothing (C2-H-214).
class SnippetTest < Minitest::Test
  def setup
    tree = Carve.parse("{$v}: x\n")
    tree = tree[:value] if tree.key?(:value)
    skip "engine predates named snippets" unless tree[:children].first[:type] == "snippet_definition"
  end

  def drawn(source)
    pdf = Carve::Hexapdf.render(source)
    out = []
    HexaPDF::Document.new(io: StringIO.new(pdf)).pages.each do |page|
      processor = HexaPDF::Content::Processor.new
      processor.define_singleton_method(:show_text) { |str| out << decode_text(str) }
      processor.define_singleton_method(:show_text_with_positioning) { |arr| out << decode_text_with_positioning(arr).string }
      page.process_contents(processor)
    end
    out.join(" ")
  end

  def test_an_inline_use_draws_the_value_and_the_definition_draws_nothing
    drawn = drawn("{$product}: Alpha\n\nBefore.\n\nUse {{ $product }} here.\n")

    assert_equal 1, drawn.scan("Alpha").size, drawn
    assert_operator drawn.index("Before."), :<, drawn.index("Alpha"), drawn
  end

  def test_a_block_use_draws_the_value_as_a_paragraph
    drawn = drawn("{$intro}: Welcome *all*\n\nBefore.\n\n{{ $intro }}\n")

    assert_equal 1, drawn.scan("Welcome").size, drawn
    assert_operator drawn.index("Before."), :<, drawn.index("Welcome"), drawn
  end

  def test_an_unresolved_use_draws_its_source_spelling
    assert_includes drawn("Use {{ $missing }} here.\n"), "{{ $missing }}"
  end
end
