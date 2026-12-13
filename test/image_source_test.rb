# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "tmpdir"
require "zlib"
require "carve/hexapdf"

# Where a local image may come from, and what its relative path is relative to.
class ImageSourceTest < Minitest::Test
  def setup
    @root = File.realpath(Dir.mktmpdir("carve-hexapdf-img"))
    FileUtils.mkdir_p(File.join(@root, "doc"))
    FileUtils.mkdir_p(File.join(@root, "doc-secret"))
    File.binwrite(File.join(@root, "doc", "ok.png"), png)
    File.binwrite(File.join(@root, "doc-secret", "s.png"), png)
    File.symlink(File.join(@root, "doc-secret", "s.png"), File.join(@root, "doc", "link.png"))
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def png
    chunk = ->(type, data) { [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N") }
    "\x89PNG\r\n\x1a\n".b + chunk.call("IHDR", [2, 2, 8, 2, 0, 0, 0].pack("NNC5")) +
      chunk.call("IDAT", Zlib::Deflate.deflate("\0\xFF\0\0\xFF\0\0".b * 2)) + chunk.call("IEND", "")
  end

  # [number of embedded images, stderr]
  def draw(src, **opts)
    path = File.join(@root, "doc", "page.crv")
    File.write(path, "![alt](#{src})\n")
    bytes = nil
    _, err = capture_io { bytes = Carve::Hexapdf.render_from_file(path, **opts) }
    [image_count(bytes), err]
  end

  def image_count(bytes)
    HexaPDF::Document.new(io: StringIO.new(bytes)).images.count
  end

  def test_a_relative_path_resolves_against_the_document_not_the_working_directory
    Dir.chdir(Dir.tmpdir) { assert_equal [1, ""], draw("ok.png") }
  end

  def test_paths_that_leave_the_document_directory_are_refused
    [File.join(@root, "doc-secret", "s.png"), "../doc-secret/s.png", "link.png"].each do |src|
      count, err = draw(src)
      assert_equal 0, count, src
      assert_includes err, "outside the image roots", src
    end
  end

  def test_a_missing_and_a_refused_image_report_the_same
    messages = ["../doc-secret/s.png", "../doc-secret/n.png"].map { |src| draw(src, image_roots: []).last.sub(src, "") }
    assert_equal 1, messages.uniq.size
    assert_equal [0, ""], draw("https://example.com/x.png")
  end

  def test_include_root_widens_the_image_root
    assert_equal [1, ""], draw("../doc-secret/s.png", include_root: @root)
  end

  def test_image_roots_replaces_the_default
    other = File.join(@root, "doc-secret")
    assert_equal 1, draw("../doc-secret/s.png", image_roots: [other]).first
    assert_equal 0, draw("ok.png", image_roots: [other]).first
    assert_equal 0, draw("ok.png", image_roots: []).first
  end

  def test_a_root_must_be_an_absolute_existing_directory
    assert_raises(ArgumentError) { draw("ok.png", image_roots: ["doc"]) }
    assert_raises(ArgumentError) { draw("ok.png", image_roots: [File.join(@root, "nope")]) }
  end

  def test_a_string_is_contained_to_the_working_directory
    Dir.chdir(File.join(@root, "doc")) do
      assert_equal 1, image_count(Carve::Hexapdf.render("![a](ok.png)\n"))
      capture_io { assert_equal 0, image_count(Carve::Hexapdf.render("![a](../doc-secret/s.png)\n")) }
      capture_io { assert_equal 0, image_count(Carve::Hexapdf.render("Inline ![a](../doc-secret/s.png) image.\n")) }
    end
  end

  def test_source_date_epoch_makes_the_output_reproducible
    with_epoch("86400") do
      first = Carve::Hexapdf.render("# A\n")
      assert_equal first, Carve::Hexapdf.render("# A\n")
      refute_equal first, Carve::Hexapdf.render("# B\n")
      info = HexaPDF::Document.new(io: StringIO.new(first)).trailer.info
      assert_equal [86_400, 86_400], [info[:CreationDate].to_i, info[:ModDate].to_i]
    end
  end

  def test_an_invalid_source_date_epoch_is_refused
    with_epoch("yesterday") { assert_raises(ArgumentError) { Carve::Hexapdf.render("# A\n") } }
  end

  def with_epoch(value)
    previous = ENV.fetch("SOURCE_DATE_EPOCH", nil)
    ENV["SOURCE_DATE_EPOCH"] = value
    yield
  ensure
    ENV["SOURCE_DATE_EPOCH"] = previous
  end
end
