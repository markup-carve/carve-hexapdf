# frozen_string_literal: true

module Carve
  module Hexapdf
    # HexaPDF returns to the last breakpoint when text joined by no-break spaces
    # does not fit, which never ends when the line has none. Such a line breaks
    # where it is full.
    class LineWrapping < ::HexaPDF::Layout::TextLayouter::SimpleLineWrapping
      private

      def add_box_item(item)
        added = super
        @break_prohibited_state = false if !added && @last_breakpoint_line_items_index.zero?
        added
      end
    end
  end
end
