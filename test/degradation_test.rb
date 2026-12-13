# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "tmpdir"
require "carve/hexapdf"

# The guide promises that content never makes the renderer raise, and that what
# cannot be drawn leaves its text.
class DegradationTest < Minitest::Test
  PNG = "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAADElEQVR4nGNgIB0AAAA0AAF2Xq7DAAAAAElFTkSuQmCC"

  def draw(source = nil, ast: nil, **opts)
    bytes = nil
    _, err = capture_io { bytes = ast ? Carve::Hexapdf.render_ast(ast, **opts) : Carve::Hexapdf.render(source, **opts) }
    doc = HexaPDF::Document.new(io: StringIO.new(bytes))
    [doc.pages.map { |page| page.contents.to_s }.join, doc.images.count, err]
  end

  def test_an_unreadable_image_draws_its_alt_text
    Dir.mktmpdir do |dir|
      { "x.svg" => "<svg/>", "x.png" => "no image", "e.png" => "", "x.pdf" => "%PDF-1.4 broken" }.each do |name, body|
        File.write(File.join(dir, name), body)
        ["![alttext](#{name})\n", "Inline ![alttext](#{name}) image.\n"].each do |source|
          text, _, err = Dir.chdir(dir) { draw(source) }
          assert_includes text, "alttext", source
          assert_includes err, "image not drawn", source
        end
      end
    end
  end

  def test_a_percent_encoded_data_uri_is_an_image
    encoded = PNG.unpack1("m").bytes.map { |byte| format("%%%02X", byte) }.join
    assert_equal 1, draw("![a](data:image/png,#{encoded})\n")[1]
    assert_equal 1, draw("![a](data:image/png;base64,#{PNG})\n")[1]
  end

  def test_a_renderer_result_that_is_no_image_leaves_the_source
    renderers = { mermaid: ->(_) { "bad" }, math: ->(*) { "bad" } }
    text, = draw("```mermaid\nsrcword\n```\n\nA $`mathword` b.\n\n$$`dispword`\n", renderers: renderers)
    %w[srcword mathword dispword].each { |word| assert_includes text, word }
  end

  def test_an_unusable_renderer_size_is_ignored
    result = { bytes: PNG.unpack1("m"), width: "wide", height: -1 }
    renderers = { mermaid: ->(_) { result }, math: ->(*) { result } }
    assert_operator draw("```mermaid\nx\n```\n\nA $`y` b.\n\n$$`z`\n", renderers: renderers)[1], :>=, 1
  end

  def test_a_table_of_header_cells_only
    text, = draw("|= Aaa |= Bbb |\n")
    assert_includes text, "Aaa"
    assert_includes text, "Bbb"
  end

  def test_short_and_empty_table_rows
    row = ->(*words) { { type: "table_row", children: words.map { |word| { type: "table_cell", children: [{ type: "cell_paragraph", children: [{ type: "text", value: word }] }] } } } }
    table = { type: "table", children: [{ type: "table_body", children: [row.("one", "two"), row.(), row.("three")] }] }
    text, = draw(ast: { type: "document", children: [table] })
    %w[one two three].each { |word| assert_includes text, word }
  end

  def test_an_unresolved_footnote_reference_keeps_its_source
    assert_includes draw("Before[^missing] after.\n").first, "[^missing]"
  end

  def test_a_block_that_fits_on_no_page_is_drawn_as_plain_text
    deep = { type: "paragraph", children: [{ type: "text", value: "deepword" }] }
    1200.times { deep = { type: "div", children: [deep] } }
    [draw("#{'> ' * 40}deepword\n"), draw("deepword\n", styles: { "paragraph" => { font_size: 10_000 } }),
     draw(ast: { type: "document", children: [deep] })].each do |text, _, err|
      assert_includes text, "deepword"
      assert_includes err, "drawn as plain text"
    end
  end

  def test_deep_nesting_with_a_source_date_epoch
    previous = ENV.fetch("SOURCE_DATE_EPOCH", nil)
    ENV["SOURCE_DATE_EPOCH"] = "1"
    assert_includes draw("#{'> ' * 60}deepword\n").first, "deepword"
  ensure
    ENV["SOURCE_DATE_EPOCH"] = previous
  end
end
