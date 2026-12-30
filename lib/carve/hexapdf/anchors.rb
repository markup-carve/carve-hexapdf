# frozen_string_literal: true

module Carve
  module Hexapdf
    # The PDF destinations of the ids a document links to.
    #
    # A block's id waits in +pending+ until the first thing drawn for the block
    # takes it as an underlay, so the destination is where that text or image
    # ends up, whatever page it is laid out on.
    class Anchors
      # Nodes that draw nothing, so a link to one is plain text.
      UNDRAWN = %w[raw_block raw_inline comment critic_comment abbreviation_def snippet_definition citation_definition].freeze

      def initialize(tree)
        ids = {}
        @targets = {}
        walk(tree) do |node|
          ids[Anchors.id_of(node)] = true unless UNDRAWN.include?(node[:type])
          name = Anchors.fragment(node[:href])
          @targets[name] = true if name
        end
        @targets.select! { |name, _| ids.key?(name) }
        @pending = []
        @placed = {}
      end

      # The id a `#id` link names, or nil for any other link.
      def self.fragment(href)
        return unless href.is_a?(String) && href.start_with?("#")

        name = href[1..].gsub(/%\h\h/) { |hex| hex[1..].hex.chr }.force_encoding(Encoding::UTF_8)
        name.valid_encoding? ? name : href[1..]
      end

      def self.id_of(node)
        attrs = node[:attrs]
        id = (attrs.is_a?(Hash) && attrs[:id]) || node[:generatedId]
        id.to_s.empty? ? nil : id.to_s
      end

      # The destination name in the PDF: ASCII, as in a URL fragment, because
      # PDF strings outside it have more than one encoding.
      def self.destination(id)
        id.b.gsub(/[^!-$&-~]/n) { |byte| format("%%%02X", byte.ord) }.force_encoding(Encoding::US_ASCII)
      end

      def target?(name)
        @targets.key?(name)
      end

      # Names the destination of whatever +node+ draws first.
      def within(node)
        id = Anchors.id_of(node)
        return yield unless id && @targets.key?(id) && !@placed.key?(id)

        @pending << id
        begin
          yield
        ensure
          @pending.delete(id)
        end
      end

      # Underlays that place the waiting destinations, or nil when none waits.
      def take
        return if @pending.empty?

        ids = @pending.dup
        @pending.clear
        [->(canvas, box) { ids.each { |id| place(id, canvas, box) } }]
      end

      # Removes the links whose target drew nothing, so no link is dead.
      def finish(document)
        missing = @targets.keys.reject { |id| @placed.key?(id) }.map { |id| Anchors.destination(id) }
        return if missing.empty?

        document.pages.each do |page|
          page[:Annots]&.value&.reject! { |annot| missing.include?(document.deref(annot)[:Dest]) }
        end
      end

      private

      # A repeated table header draws again on every page; the first one counts.
      def place(id, canvas, box)
        return if @placed.key?(id) || canvas.context.type != :Page

        @placed[id] = true
        left, top = canvas.graphics_state.ctm.evaluate(0, box.height)
        canvas.context.document.destinations.create_xyz(canvas.context,
                                                        name: Anchors.destination(id), left: left, top: top)
      end

      # Iterative, since the tree may be too deep to recurse into.
      def walk(tree)
        stack = [tree]
        until stack.empty?
          item = stack.pop
          case item
          when Hash
            yield item
            stack.concat(item.values)
          when Array then stack.concat(item)
          end
        end
      end
    end
  end
end
