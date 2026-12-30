# frozen_string_literal: true

require_relative "anchors"

module Carve
  module Hexapdf
    # The text a cross-reference draws: the plain text of a heading, or the
    # label and number of a caption or panel (C2-H-096).
    class CrossReferences
      # Inlines that give no text to a reference (C2-H-143).
      SILENT = %w[footnote_ref inline_footnote xref symbol emoji raw_inline critic_comment comment citation_group].freeze
      # Inlines drawn as they stand; the font decides between glyph and source.
      LEAVES = %w[smart_punctuation non_breaking_space].freeze
      # The budget of one render for generated text (C2-H-201).
      BUDGET = 1_000_000
      BUDGET_FACTOR = 8
      # Blocks that are panels of a figure group when they carry a caption (C2-A-084).
      CAPTIONED_PANELS = %w[paragraph code_block block_quote].freeze

      # What is left for generated text. A layout that is thrown away gives back what it took.
      attr_accessor :budget

      def initialize(tree)
        @budget = [BUDGET, BUDGET_FACTOR * tree[:srcByteLength].to_i].max
        @targets = {}
        @texts = {}.compare_by_identity
        walk(tree) { |node| add_targets(node) }
      end

      # The inline nodes to draw for a resolved +xref+: its key where the target
      # is unknown or the budget is spent.
      def inlines(xref)
        id = Anchors.fragment(xref[:href])
        content, number = @targets[id]
        nodes, cost = @texts[content] ||= priced(number ? label(content) : leaves(content))
        number = "#{' ' unless nodes.empty?}#{number}" if number
        cost += number.to_s.bytesize
        return [text_node(xref[:key])] if cost.zero?
        return over_budget(xref) if cost > @budget

        @budget -= cost
        number ? [*nodes, text_node(number)] : nodes
      end

      # What stands for an extension this renderer does not draw: the fallback a
      # qualified one carries, which is the copy the engine resolved (C2-X-023,
      # C2-X-032), or the children of an unqualified one.
      def self.extension_content(node)
        Array(node.key?(:fallback) ? node[:fallback] : node[:children])
      end

      private

      # The cost of a text is its size in HTML.
      def priced(nodes)
        text = nodes.map { |node| node[:value] || node[:glyph] || node[:source] || "\u00A0" }.join
        [nodes, text.bytesize + 4 * text.count("&\u00A0") + 3 * text.count("<>")]
      end

      def over_budget(xref)
        warn "carve-hexapdf: derived-text-budget: cross-references print their id, the text of their targets is too long" unless @warned
        @warned = true
        [text_node(xref[:key])]
      end

      # The first node with an id is its target (C2-A-039).
      def add_targets(node)
        id = Anchors.id_of(node)
        @targets[id] ||= [node[:children], nil] if id && node[:type] == "heading"
        content = captioned(node)
        label, number = numbered(content[:caption])
        return unless number

        @targets[id] ||= [label, number] if id
        add_panels(content, label, number) if content[:type] == "figure_group"
      end

      def add_panels(group, label, number)
        panels = Array(group[:children]).select { |child| panel?(child) }
        panels.zip("a"..).each do |panel, letter|
          id = Anchors.id_of(panel)
          @targets[id] ||= [label, "#{number}#{letter}"] if id
        end
      end

      def panel?(node)
        content = captioned(node)
        content[:type] == "table" || (CAPTIONED_PANELS.include?(content[:type]) && content[:caption])
      end

      # An extension may stand for one captioned code block (C2-X-082).
      def captioned(node)
        return node unless node[:type] == "block_extension"

        source = node[:source]
        claimed = source ? source[:form] == "fence" : Array(node[:children]).empty? && (node[:slots] || {}).empty?
        content = Array(node[:fallback])
        claimed && content.size == 1 && content.first[:type] == "code_block" ? content.first : node
      end

      # The inlines before the number of a caption, and the number.
      def numbered(caption)
        return unless caption.is_a?(Hash)

        Array(caption[:children]).each do |block|
          inlines = Array(block[:children])
          at = inlines.index { |inline| inline[:type] == "caption_number" }
          return [inlines.first(at), inlines[at][:n]] if at
        end
        nil
      end

      def label(content)
        nodes = leaves(content, symbols: true)
        nodes.pop if nodes.last && nodes.last[:type] == "text" && nodes.last[:value].rstrip!&.empty?
        nodes
      end

      # Iterative, since the tree may be too deep to recurse into. Only a label
      # draws a symbol, as its caption does (C2-B-208).
      def leaves(nodes, symbols: false)
        stack = Array(nodes).reverse
        out = []
        until stack.empty?
          node = stack.pop
          if LEAVES.include?(node[:type])
            out << node.except(:attrs)
          elsif (value = leaf_text(node, symbols))
            append(out, value)
          else
            stack.concat(content(node).reverse)
          end
        end
        out
      end

      # Joined, so two text nodes are never neighbors.
      def append(out, value)
        return if value.empty?
        return out << text_node(value) unless out.last && out.last[:type] == "text"

        out.last[:value] << value
      end

      def leaf_text(node, symbols)
        case node[:type]
        when "text", "code", "literal_inline", "math" then node[:value].to_s
        when "soft_break", "hard_break" then " "
        when "image" then node[:alt].to_s
        when "autolink" then (node[:text] || node[:href]).to_s
        when "abbreviation" then node[:key].to_s
        when "mention" then "@#{node[:target]}"
        when "tag" then "##{node[:name]}"
        when "caption_number" then node[:n].to_s
        when "symbol", "emoji" then symbols ? ":#{node[:name]}:" : ""
        when *SILENT then ""
        end
      end

      def content(node)
        case node[:type]
        when "ruby"
          Array(node[:pairs]).flat_map { |pair| [*pair[:base], text_node("("), *pair[:annotation], text_node(")")] }
        when "inline_extension" then node[:name] == "index" ? [] : Array(node[:children])
        else Array(node[:children])
        end
      end

      def text_node(value)
        { type: "text", value: value.to_s.dup }
      end

      # In document order. Iterative, since the tree may be too deep to recurse into.
      def walk(tree)
        stack = [tree]
        until stack.empty?
          item = stack.pop
          case item
          when Hash
            next if Anchors::UNDRAWN.include?(item[:type])

            yield item
            # An id outside the drawn fallback of an extension is no target.
            stack.concat((item.key?(:fallback) ? item.except(:children, :slots) : item).values.reverse)
          when Array then stack.concat(item.reverse)
          end
        end
      end
    end
  end
end
