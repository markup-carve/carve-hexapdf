# frozen_string_literal: true

module Carve
  module Hexapdf
    # HexaPDF returns to the last breakpoint when text joined by no-break spaces
    # does not fit, which never ends when the line has none. Such a line breaks
    # where it is full, and a word after nothing but indentation is split there.
    class LineWrapping < ::HexaPDF::Layout::TextLayouter::SimpleLineWrapping
      private

      def add_box_item(item)
        return true if super
        return false unless @last_breakpoint_line_items_index.zero?

        @break_prohibited_state = false
        head = head_after_indentation(item)
        head ? super(head) : false
      end

      # Splits +item+ in the item list and returns the part that fits.
      def head_after_indentation(item)
        return unless item.is_a?(::HexaPDF::Layout::TextFragment) && item.items.size > 1 && indentation_only?

        size = (1..item.items.size).bsearch { |n| @width + part(item, 0, n).width > @available_width }.to_i - 1
        return if size < 1

        index = (@beginning_of_line_index...@items.size).find { |i| @items[i].item.equal?(item) }
        return unless index

        parts = [part(item, 0, size), part(item, size, item.items.size - size)]
        @items = @items.dup
        @items[index, 1] = parts.map { |fragment| ::HexaPDF::Layout::TextLayouter::Box.new(fragment) }
        parts.first
      end

      def part(item, start, size)
        item.dup_attributes(item.items[start, size].freeze)
      end

      # HexaPDF hands a no-break space over as the glyph of a plain space.
      def indentation_only?
        @line_items.any? && @line_items.all? do |item|
          item.is_a?(::HexaPDF::Layout::TextFragment) &&
            item.items.all? { |glyph| glyph.is_a?(Numeric) || glyph.str == " " }
        end
      end
    end
  end
end
