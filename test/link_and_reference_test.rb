# frozen_string_literal: true

require "minitest/autorun"
require "cgi"
require "stringio"
require "tmpdir"
require "carve/hexapdf"

# Where a click leads, and what is drawn for a reference or an include that
# nothing resolved. The engine's HTML is the measure of the text.
class LinkAndReferenceTest < Minitest::Test
  PNG = "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAADElEQVR4nGNgIB0AAAA0AAF2Xq7DAAAAAElFTkSuQmCC"
  IMAGE = "![img](data:image/png;base64,#{PNG})"

  class Text < HexaPDF::Content::Processor
    attr_reader :text

    def initialize
      super
      @text = +""
    end

    def show_text(str)
      @text << decode_text(str)
    end
    alias show_text_with_positioning show_text
  end

  def page(source, **opts)
    HexaPDF::Document.new(io: StringIO.new(Carve::Hexapdf.render(source, **opts))).pages[0]
  end

  def text(source, **opts)
    processor = Text.new
    page(source, **opts).process_contents(processor)
    processor.text
  end

  def links(source, **opts)
    page(source, **opts)[:Annots].to_a.map { |annot| annot[:Dest] || annot[:A][:URI] }
  end

  def html_text(source)
    CGI.unescapeHTML(Carve.to_html(source).gsub(/<[^>]*>/, ""))
  end

  def test_a_link_inside_link_text_is_unwrapped
    assert_equal ["https://a.org"], links("[<https://b.org>](https://a.org)\n")
    assert_equal "https://b.org", text("[<https://b.org>](https://a.org)\n")
    assert_equal ["https://a.org"] * 3, links("[a [b](https://b.org) c](https://a.org)\n")
    assert_equal ["Top"], links("[<https://b.org>](#Top)\n\n# Top\n")
  end

  def test_a_link_around_an_image_is_clickable
    assert_equal ["https://a.org"], links("[#{IMAGE}](https://a.org)\n")
    assert_equal ["Top"], links("[#{IMAGE}](#Top)\n\n# Top\n")
    assert_empty links("[#{IMAGE}](#gone)\n")
    assert_empty links("Text #{IMAGE}.\n")
  end

  def test_a_link_around_a_rendered_formula_is_clickable
    math = ->(*) { PNG.unpack1("m") }
    assert_equal ["https://a.org"], links("[$`x`](https://a.org)\n", renderers: { math: math })
  end

  def test_an_overlay_of_the_link_style_is_drawn
    drawn = 0
    styles = { "link" => { overlays: [->(*) { drawn += 1 }].freeze } }
    assert_equal ["https://a.org", "https://b.org"], links("[a](https://a.org) [b](https://b.org)\n", styles: styles)
    assert_equal ["Top"], links("[a](#Top)\n\n# Top\n", styles: styles)
    assert_equal 3, drawn
  end

  def test_an_email_autolink_hides_its_scheme
    assert_equal "Contact a@b.org.", text("Contact <a@b.org>.\n")
    assert_equal ["mailto:a@b.org"], links("Contact <a@b.org>.\n")
  end

  def test_an_unresolved_reference_keeps_its_source
    [
      "[x][nope] and ![img][nope]", "![img][nope]", "[nope][]", "[*x*][nope]", "[x][No  Way]", "![][nope]",
      "[x][no]{.c}{#i}", "[x][no]{:de}", "[x][no]{a b=c title=\"T\"}", "[x][no]{k=\"a b\" j=\"q\\\"r\"}",
    ].each { |source| assert_equal html_text("#{source}\n"), text("#{source}\n"), source }
  end

  def test_a_link_inside_an_unresolved_reference_still_works
    assert_equal ["https://b.org"], links("[a <https://b.org>][nope]\n")
  end

  def test_an_empty_destination_is_no_unresolved_reference
    assert_equal "x", text("[x]()\n")
  end

  def test_an_include_that_was_not_expanded_keeps_its_options
    [
      '{{ "a b.txt" @code:ruby }}', "{{ a.crv #sec @shift:auto }}", "{{ a.crv @lines:1-3 @shift:-1 @foo:\"x y\" @bar }}",
      '{{ a.csv @code @rows:2-3 @cols:"a,b c" }}', '{{ "a\"b\\\\ c.crv" @region:x }}', '{{ a.crv @cols:"a,,b" }}',
      '{{ a.csv @cols:"a,\"b\",c\\\\d" @code:csv }}',
      '{{ data.csv @cols:"last\\,first,age" }}',
    ].each { |source| assert_equal html_text("#{source}\n"), text("#{source}\n"), source }
  end

  def test_an_include_that_was_not_found_keeps_its_options
    Dir.mktmpdir do |dir|
      drawn = text("{{ gone.txt @code:ruby }}\n", include_root: dir, source_path: File.join(dir, "a.crv"), on_includes: ->(**) {})
      assert_equal "{{ gone.txt @code:ruby }}", drawn
    end
  end
end
