# frozen_string_literal: true

require "stringio"

module Carve
  module Hexapdf
    # Turns an image +src+ into something HexaPDF can load: the real path of a
    # local file inside one of the roots, or a decoded +data:+ URI.
    #
    # HexaPDF also draws the first page of a PDF given as an image, so an
    # unrestricted path would copy a readable document into the output.
    class ImageSource
      PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b

      # HexaPDF reads the image data of a PNG only when it writes the PDF, up to
      # the chunk after it, and raises there when the file ends too early.
      def self.truncated_png?(source)
        return File.open(source, "rb") { |io| truncated_png?(io) } if source.is_a?(String)

        source.rewind
        return false unless source.read(8) == PNG_SIGNATURE

        in_data = false
        while (header = source.read(8)) && header.bytesize == 8
          length, type = header.unpack("Na4")
          return false if in_data && type != "IDAT"

          in_data = type == "IDAT"
          source.seek(length + 4, IO::SEEK_CUR)
        end
        true
      end

      def initialize(base: nil, roots: nil)
        @base = File.expand_path(base || Dir.pwd)
        @roots = (roots || [@base]).map { |root| real_root(root) }
      end

      # nil for a remote URL, an unreadable file and a path outside the roots.
      def resolve(src)
        return if src.empty?
        return data_uri(src) if src.start_with?("data:")

        return if src.match?(%r{\A[a-z][a-z0-9+.-]*://}i)

        real = real_file(src)
        return real if real && @roots.any? { |root| real.start_with?(root) }

        # One message for both cases, so a document cannot probe for files.
        warn "carve-hexapdf: image missing or outside the image roots: #{src.inspect}"
        nil
      end

      private

      def real_root(root)
        root = root.to_s
        raise ArgumentError, "image_roots: must be absolute paths, got #{root.inspect}" unless File.absolute_path?(root)
        raise ArgumentError, "image_roots: no such directory: #{root}" unless File.directory?(root)

        File.join(File.realpath(root), "")
      end

      # Joined, not expanded: File.expand_path would read a leading "~" as a
      # home directory.
      def real_file(src)
        path = File.absolute_path?(src) ? src : File.join(@base, src)
        real = File.realpath(path)
        real if File.file?(real)
      rescue SystemCallError, ArgumentError
        nil
      end

      def data_uri(src)
        meta, data = src.split(",", 2)
        return unless data

        data = data.b.gsub(/%(\h\h)/) { $1.hex.chr }
        StringIO.new(meta.include?(";base64") ? data.unpack1("m") : data)
      end
    end
  end
end
