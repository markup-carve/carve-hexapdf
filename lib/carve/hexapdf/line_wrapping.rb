# frozen_string_literal: true

module Carve
  module Hexapdf
    # HexaPDF returns to the last breakpoint when text joined by no-break spaces
    # does not fit, which never ends when the line has none. Such a line breaks
    # where it is full, and a word after nothing but indentation is split there.
    class LineWrapping < ::HexaPDF::Layout::TextLayouter::SimpleLineWrapping
      def fixed_width_wrapping
        @splits_words = true
        rest = super
        return rest unless @head

        # The line with the head of a split word found no room.
        position = @last_breakpoint_index - @beginning_of_line_index
        rest[0...position] + [::HexaPDF::Layout::TextLayouter::Box.new(@head)] + rest[position..]
      end

      private

      def add_box_item(item)
        return true if super

        if @last_breakpoint_line_items_index.zero?
          @break_prohibited_state = false
          split_word(item) if @splits_words && indented_word?(item)
        end
        false
      end

      def reset_after_line_break(index)
        super
        @head = nil
      end

      # Puts what fits of +item+ on the line and leaves the rest as a breakpoint.
      # The item list is copied once, since the text box fits it again.
      def split_word(item)
        size = (1..item.items.size).bsearch { |n| @width + part(item, 0, n).width > @available_width }.to_i - 1
        return if size < 1

        index = (@beginning_of_line_index...@items.size).find { |i| @items[i].item.equal?(item) }
        return unless index

        @items = @items.dup unless @copied
        @copied = true
        @items[index] = ::HexaPDF::Layout::TextLayouter::Box.new(part(item, size, item.items.size - size))
        @head = part(item, 0, size)
        @line_items << @head
        @width += @head.width
        update_last_breakpoint(index)
        @break_prohibited_state = true
      end

      def part(item, start, size)
        item.dup_attributes(item.items[start, size].freeze)
      end

      # HexaPDF hands a no-break space over as the glyph of a plain space.
      def indented_word?(item)
        fragment = ::HexaPDF::Layout::TextFragment
        return false unless item.is_a?(fragment) && item.items.size > 1 && @line_items.any?

        @line_items.all? { |lead| lead.is_a?(fragment) && lead.items.all? { |glyph| glyph.is_a?(Numeric) || glyph.str == " " } }
      end
    end
  end
end
