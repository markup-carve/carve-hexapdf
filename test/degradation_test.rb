# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "tmpdir"
require "carve/hexapdf"

# The guide promises that content never makes the renderer raise, and that what
# cannot be drawn leaves its text.
class DegradationTest < Minitest::Test
  PNG = "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAADElEQVR4nGNgIB0AAAA0AAF2Xq7DAAAAAElFTkSuQmCC"

  class Text < HexaPDF::Content::Processor
    def show_text(str)
      (@text ||= +"") << decode_text(str)
    end
    alias show_text_with_positioning show_text

    def to_s = @text.to_s
  end

  def decoded(page)
    Text.new.tap { |processor| page.process_contents(processor) }.to_s
  end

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

  # HexaPDF draws the first part of a split table before a later part fails.
  def test_a_table_that_fits_on_no_page_is_drawn_once
    table = "| [First](https://a.org) | value |\n| Mark | 1 |\n#{"| ^ | 2 |\n" * 60}"
    bytes = nil
    capture_io { bytes = Carve::Hexapdf.render("Before.\n\n#{table}\nAfter.\n") }
    doc = HexaPDF::Document.new(io: StringIO.new(bytes))
    text = doc.pages.map { |page| page.contents.to_s }.join

    assert_equal 1, doc.pages.count
    %w[Before First Mark After].each { |word| assert_equal 1, text.scan(word).size, word }
    assert_empty doc.pages[0][:Annots].to_a
  end

  def test_the_plain_text_keeps_inlines_and_footnotes
    table = "| <https://a.org> :smile: ^[NoteBody] | @user |\n| Mark | 1 |\n#{"| ^ | 2 |\n" * 60}"
    bytes = nil
    capture_io { bytes = Carve::Hexapdf.render("#{table}\nAfter^[Second].\n") }
    text = HexaPDF::Document.new(io: StringIO.new(bytes)).pages.map { |page| decoded(page) }.join
    ["https://a.org :smile: [1]", "@user", "After[2]", "1. NoteBody", "2. Second"].each { |part| assert_includes text, part }
    assert_equal 1, text.scan("NoteBody").size
  end

  # A block of this many nested quotes fits on no page.
  def fallback(inlines, *defs)
    deep = 60.times.inject({ type: "paragraph", children: inlines }) { |inner, _| { type: "block_quote", children: [inner] } }
    bytes = nil
    _, err = capture_io { bytes = Carve::Hexapdf.render_ast({ type: "document", children: [{ type: "div", children: [deep, *defs] }] }) }
    assert_includes err, "div drawn as plain text"
    HexaPDF::Document.new(io: StringIO.new(bytes)).pages.map { |page| decoded(page) }.join
  end

  def test_the_plain_text_of_notes_extensions_and_ruby
    word = ->(value) { { type: "text", value: value } }
    note = { type: "footnote", key: "a", children: [{ type: "paragraph", children: [word.("Body")] }] }
    assert_equal "x[1]1. Body", fallback([word.("x"), { type: "footnote_ref", key: "a" }], note)

    inline = { type: "inline_footnote", children: [word.("Body")] }
    assert_equal "x[1]1. Body", fallback([word.("x"), { type: "inline_extension", children: [], fallback: [inline] }])

    base = 5.times.inject(word.("base")) { |inner, _| { type: "inline_extension", children: [inner] } }
    assert_equal "base(over)", fallback([{ type: "ruby", pairs: [{ base: [base], annotation: [word.("over")] }] }])
  end

  def test_the_plain_text_drops_comments_and_keeps_a_bare_link
    hidden = [{ type: "critic_comment", value: "secret" }, { type: "raw_inline", format: "html", value: "<b>" }]
    link = { type: "link", href: "https://a.org", children: [] }
    assert_equal "(https://a.org)", fallback([*hidden, { type: "ruby", pairs: [{ base: hidden, annotation: [link] }] }])
  end

  def test_the_plain_text_of_endnotes_keeps_references
    source = "a[^a]\n\n[^a]: see [^missing] and [^a] now\n"
    text = nil
    capture_io do
      bytes = Carve::Hexapdf.render(source, styles: { "footnote" => { font_size: 900 } })
      text = HexaPDF::Document.new(io: StringIO.new(bytes)).pages.map { |page| decoded(page) }.join
    end
    assert_includes text, "see [^missing] and [1] now"
  end

  PAGE_BREAK = { type: "thematic_break", attrs: { classes: ["page-break"] } }.freeze

  def section_pages(*children, **opts)
    ast = { type: "document", children: [{ type: "section", children: children }] }
    bytes = nil
    capture_io { bytes = Carve::Hexapdf.render_ast(ast, **opts) }
    HexaPDF::Document.new(io: StringIO.new(bytes)).pages.map { |page| decoded(page) }
  end

  def test_a_block_that_fails_while_it_is_drawn_leaves_no_blank_page
    para = ->(text) { { type: "paragraph", children: [{ type: "text", value: text }] } }
    pages = section_pages(para.("word " * 60), PAGE_BREAK, para.("two"), styles: { "paragraph" => { width: 100, height: 20 } })
    assert_equal 1, pages.size
    assert_includes pages.first, "two"
  end

  def test_a_page_break_after_a_block_that_draws_nothing_adds_no_page
    para = { type: "paragraph", children: [{ type: "text", value: "one" }] }
    blank = { type: "paragraph", children: [{ type: "text", value: "  " }] }
    [{ type: "div", children: [] }, blank].each { |empty| assert_equal ["one"], section_pages(empty, PAGE_BREAK, para) }
  end

  def test_a_page_break_inside_a_section_starts_one_page
    page_break = { type: "thematic_break", attrs: { classes: ["page-break"] } }
    para = ->(text) { { type: "paragraph", children: [{ type: "text", value: text }] } }
    section = { type: "section", children: [page_break, para.("one"), page_break, page_break, para.("two")] }
    doc = HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render_ast({ type: "document", children: [section] })))
    assert_equal [true, false], doc.pages.map { |page| page.contents.include?("one") }
  end

  def test_a_png_cut_off_in_its_data_draws_its_alt_text
    whole = PNG.unpack1("m")
    head = whole.index("IDAT") + 4
    size = whole[head - 8, 4].unpack1("N")
    [head - 6, head, head + 3, head + size, head + size + 4].each do |length|
      src = "data:image/png;base64,#{[whole[0, length]].pack('m0')}"
      ["![alttext](#{src})\n", "Inline ![alttext](#{src}) image.\n"].each do |source|
        text, images, err = draw(source)
        assert_includes text, "alttext", length
        assert_equal 0, images
        assert_includes err, "image not drawn, incomplete PNG data"
      end
    end
  end

  def test_a_cut_off_png_file_and_renderer_result
    cut = PNG.unpack1("m")[0, 50]
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "cut.png"), cut)
      assert_includes draw("![alttext](cut.png)\n", source_path: File.join(dir, "a.crv"), include_root: dir).first, "alttext"
    end
    assert_includes draw("```mermaid\nsrcword\n```\n", renderers: { mermaid: ->(_) { cut } }).first, "srcword"
  end

  def test_deep_nesting_with_a_source_date_epoch
    previous = ENV.fetch("SOURCE_DATE_EPOCH", nil)
    ENV["SOURCE_DATE_EPOCH"] = "1"
    assert_includes draw("#{'> ' * 60}deepword\n").first, "deepword"
  ensure
    ENV["SOURCE_DATE_EPOCH"] = previous
  end
end
