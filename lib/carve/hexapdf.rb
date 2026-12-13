# frozen_string_literal: true

require "hexapdf"
require "carve"
require "digest"
require "json"

require_relative "hexapdf/version"
require_relative "hexapdf/image_source"
require_relative "hexapdf/style_map"
require_relative "hexapdf/renderer"

module Carve
  # Render Carve markup to PDF using the pure-Ruby HexaPDF layout engine.
  #
  #   pdf_bytes = Carve::Hexapdf.render("# Hello *world*")
  #   Carve::Hexapdf.render_file("# Report", "out.pdf")
  #
  # The Carve source is parsed with +Carve.parse+ (from the carve-lang gem) and
  # the resulting AST is walked by {Renderer}, which drives a
  # HexaPDF::Composer. Bold/italic map to font variants, inline code to a
  # monospace font, links to colored runs with URI overlays; block nodes map to
  # HexaPDF text/list/table/container/image boxes.
  #
  # NOTE ON LICENSING: HexaPDF is dual-licensed AGPL-3.0 / commercial. Software
  # that is distributed or offered over a network while depending on HexaPDF
  # must comply with the AGPL or hold a HexaPDF commercial license. This gem
  # (MIT) only bridges to it; your use of HexaPDF is governed by HexaPDF's own
  # terms.
  module Hexapdf
    # Raised when the installed engine does not produce the Carve 0.2 tree.
    class EngineError < StandardError; end

    class << self
      # Render Carve +source+ to a PDF and return the document as a binary
      # String.
      #
      # Options:
      #   page_size::   HexaPDF page size (default +:A4+).
      #   margin::      page margin in points (default 45).
      #   base_font::   proportional font family (default "Times").
      #   code_font::   monospace font family (default "Courier").
      #   link_color::  fill color for links (default "hp-blue").
      #   styles::      hierarchical style map for PDF output.
      #   renderers::   Hash of callables that turn math / diagram source into
      #                 raster images, so those constructs render as images
      #                 instead of degrading to source. Keys:
      #                 +:math+ -> callable(tex, display_bool);
      #                 +:mermaid+ / +:graphviz+ / +:chart+ -> callable(source).
      #                 Return PNG/JPG bytes as a String, or a Hash with
      #                 +:bytes+ and optional +:width+/+:height+ (points) to
      #                 control the drawn size; anything else degrades the
      #                 construct to its monospace source.
      #   image_roots:: absolute directories local images may be read from.
      #                 Default: the directory of +source_path:+ plus
      #                 +include_root:+, or the working directory without a
      #                 +source_path:+. A list replaces the default; +[]+ refuses
      #                 every local file.
      def render(source, include_root: nil, source_path: nil, extensions: nil,
                 profile: nil, on_includes: nil, image_roots: nil, **opts)
        ast = parse_source(source, include_root: include_root, source_path: source_path,
                           extensions: extensions, profile: profile,
                           on_includes: on_includes)
        image_base = source_path && File.dirname(File.expand_path(source_path))
        image_roots ||= [image_base, include_root].compact if image_base
        render_ast(ast, image_base: image_base, image_roots: image_roots, **opts)
      end

      # Render the Carve document at +path+, with its <tt>{{ path }}</tt>
      # includes expanded, and return the PDF bytes.
      #
      #   Carve::Hexapdf.render_from_file("report/index.crv")
      #
      # NOT to be confused with {render_file}, which takes Carve SOURCE and
      # writes the PDF out. This one READS the Carve and hands the bytes back.
      #
      # Containment defaults to the input file's own directory, so a sibling or
      # a file below it resolves and nothing above it does. +include_root:+
      # widens or moves that root, and reaches the engine as the caller wrote
      # it: the engine refuses a relative root, which is what keeps containment
      # off whatever directory the process happens to run in.
      def render_from_file(path, include_root: nil, **opts)
        absolute = File.expand_path(path)
        root = include_root || File.dirname(absolute)
        render(File.read(absolute), include_root: root, source_path: absolute, **opts)
      end

      # Render an already-parsed Carve AST Hash (see +Carve.parse+) to PDF
      # bytes. Useful when the AST is inspected or transformed before render.
      #
      # A relative image path resolves against +image_base:+ (default: the
      # working directory), and +image_roots:+ defaults to that directory.
      def render_ast(ast, page_size: :A4, margin: 45, base_font: nil,
                     code_font: nil, link_color: nil,
                     highlight_color: nil, styles: nil, renderers: nil,
                     image_base: nil, image_roots: nil)
        images = ImageSource.new(base: image_base, roots: image_roots)
        epoch = source_date_epoch
        composer = ::HexaPDF::Composer.new(page_size: page_size, margin: margin)
        Renderer.new(composer, base_font: base_font, code_font: code_font,
                     link_color: link_color, highlight_color: highlight_color,
                     styles: styles, renderers: renderers,
                     images: images).render_document(expand_snippets(ast))
        return composer.write_to_string unless epoch

        stamp(composer.document, ast, epoch)
        composer.write_to_string(update_fields: false)
      end

      # Render Carve +source+ and write the PDF to +path+. Returns +path+.
      #
      # +source+ is a String with no identity of its own, so a directive stays
      # literal unless the caller names both +include_root:+ and +source_path:+.
      def render_file(source, path, **opts)
        File.binwrite(path, render(source, **opts))
        path
      end

      private

      # https://reproducible-builds.org/specs/source-date-epoch/
      def source_date_epoch
        value = ENV.fetch("SOURCE_DATE_EPOCH", "")
        return if value.empty?
        raise ArgumentError, "SOURCE_DATE_EPOCH must be a whole number of seconds, got #{value.inspect}" unless value.match?(/\A\d{1,11}\z/)

        Time.at(value.to_i).utc
      end

      # HexaPDF writes the current time and a random file ID by default.
      def stamp(document, ast, time)
        document.trailer.info[:CreationDate] = time
        document.trailer.info[:ModDate] = time
        id = Digest::MD5.digest("#{time.to_i}\0#{JSON.generate(ast, max_nesting: false)}")
        document.trailer[:ID] = [id, id]
      end

      # The AST to draw: expanded when the caller named a root and a document.
      #
      # A String reaching this with neither is parsed as it stands, so a
      # directive in it is text. That is the only thing a caller with no file
      # can be given: a relative include has nothing to resolve against.
      def parse_source(source, include_root:, source_path:, extensions:, profile:,
                       on_includes:)
        if include_root.nil? || source_path.nil?
          unless extensions.nil? && profile.nil?
            raise ArgumentError,
                  "extensions: and profile: reach the engine on the include path only; " \
                  "pass include_root: and source_path:, or drop them"
          end

          return require_tree_v2(::Carve.parse(source))
        end

        result = ::Carve.parse_with_includes(source, root: include_root,
                                                     source_path: source_path,
                                                     extensions: extensions,
                                                     profile: profile)
        report_includes(result, on_includes)
        tree = require_tree_v2(result[:value])
        return tree if Array(extensions).empty?

        render_view(tree, extensions)
      end

      # A snippet use has no children: its copy exists only in the render
      # view (C2-N-091, C2-A-221), so a tree that holds one is drawn from there.
      def expand_snippets(tree)
        snippet_use?(tree) ? render_view(tree, nil) : tree
      end

      def snippet_use?(node)
        case node
        when Hash then node[:type] == "snippet_use" || node.each_value.any? { |value| snippet_use?(value) }
        when Array then node.any? { |value| snippet_use?(value) }
        else false
        end
      end

      # The view the HTML renderer would draw. Document transforms (heading
      # numbers, autolink, the table of contents) edit that view only, never
      # the parse tree (C2-X-053), so a host transform registered after them
      # hands it back. The expanded tree goes in, so the drawn document is the
      # one the include report describes.
      def render_view(tree, extensions)
        view = nil
        capture = ->(document) { view = document }
        ::Carve.render_with_host(tree: tree,
                                 options: { extensions: Array(extensions).map(&:to_s) },
                                 transforms: [capture])
        require_tree_v2(JSON.parse(JSON.generate(view, max_nesting: false), symbolize_names: true, max_nesting: false))
      end

      # The renderer reads the 0.2 tree. The 0.2.1 engine uses AST contract 3.0;
      # the released 0.2.0 engine uses 2.0. Both carry the same node fields this
      # renderer reads, while a 0.1 tree has a different shape.
      def require_tree_v2(tree)
        version = tree.is_a?(Hash) ? tree[:astVersion].to_s : ""
        return tree if version.start_with?("2.", "3.")

        raise ::Carve::Hexapdf::EngineError,
              "carve-hexapdf needs the Carve 0.2 engine (AST contract 2.x or 3.x); the installed " \
              "carve-lang #{::Carve::VERSION} produced #{version.empty? ? 'a 0.1 tree' : "contract #{version}"}"
      end

      # Hand the caller everything expansion found, or say what degraded.
      #
      # With +on_includes:+ the caller owns reporting and gets the dependency
      # identities with it. Without it the sanitized warnings go to stderr,
      # because a document that silently lost half its content is the failure
      # this exists to prevent.
      def report_includes(result, on_includes)
        if on_includes
          on_includes.call(warnings: Array(result[:warnings]),
                           dependencies: Array(result[:dependencies]),
                           suppressed_warnings: result[:suppressedWarnings].to_i)
          return
        end

        # A 0.2 diagnostic names its cause in `code` (C2-N-013) and the
        # included file it points into in `file`, never a host path.
        Array(result[:warnings]).each do |warning|
          where = warning[:file] ? "#{warning[:file]}: " : ""
          $stderr.puts "carve-hexapdf: #{where}#{warning[:code]}: #{warning[:message]}"
        end
        suppressed = result[:suppressedWarnings].to_i
        return unless suppressed.positive?

        $stderr.puts "carve-hexapdf: #{suppressed} further include warnings suppressed"
      end
    end
  end
end
