# frozen_string_literal: true

module Carve
  module Hexapdf
    # Extends a HexaPDF::Composer so that a group of boxes is drawn completely
    # or not at all. HexaPDF draws the parts of a split box one by one and
    # raises when a later part fits on no page.
    module AtomicDrawing
      # A frame that gives up the area of a box but leaves the drawing for later.
      module QueuingFrame
        attr_accessor :queue

        def draw(canvas, fit_result)
          return super unless queue

          queue << [canvas, fit_result, dup]
          remove_area(fit_result.mask)
        end
      end

      # Whether the last block had a place for all of its boxes.
      attr_reader :placed

      # Draws what the block adds once all of it has a place. When the block
      # raises, the composer is back where it was and the page is untouched.
      def atomically
        state = [@page, @canvas, @frame.dup, @next_page_style]
        page_count = document.pages.count
        @queue = []
        @placed = false
        @frame = queuing(@frame)
        begin
          yield
        rescue ::HexaPDF::Error, SystemStackError
          @page, @canvas, @frame, @next_page_style = state
          document.pages.delete_at(-1) while document.pages.count > page_count
          raise
        ensure
          queue = @queue
          @queue = nil
        end
        @frame.queue = nil
        @placed = true
        queue.each { |canvas, fit_result, frame| draw_queued(canvas, fit_result, frame) }
      end

      def new_page(...)
        super.tap { @frame = queuing(@frame) if @queue }
      end

      # The frame cannot tell, since a float or an unmasked box draws without
      # moving +y+ or cutting the frame shape.
      def page_empty?
        canvas.contents.empty? && (@queue || []).none? do |queued, fit_result, _|
          queued.equal?(canvas) && fit_result.box.width != 0 && fit_result.box.height != 0
        end
      end

      private

      # HexaPDF raises here for a box of fixed height that overflows. What comes
      # next is drawn in place of that box.
      def draw_queued(canvas, fit_result, frame)
        fit_result.draw(canvas)
      rescue ::HexaPDF::Error
        @page = canvas.context
        @canvas = canvas
        @frame = frame
        document.pages.delete_at(-1) while document.pages.count > @page.index + 1
        raise
      end

      def queuing(frame)
        frame.extend(QueuingFrame).tap { |extended| extended.queue = @queue }
      end
    end
  end
end
