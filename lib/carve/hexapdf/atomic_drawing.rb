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

          queue << [canvas, fit_result]
          remove_area(fit_result.mask)
        end
      end

      # Draws what the block adds once all of it has a place. When the block
      # raises, the composer is back where it was and the page is untouched.
      def atomically
        state = [@page, @canvas, @frame.dup, @next_page_style]
        page_count = document.pages.count
        @queue = []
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
        queue.each { |canvas, fit_result| fit_result.draw(canvas) }
      end

      def new_page(...)
        super.tap { @frame = queuing(@frame) if @queue }
      end

      # The frame cannot tell, since a float or an unmasked box draws without
      # moving +y+ or cutting the frame shape.
      def page_empty?
        canvas.contents.empty? && (@queue || []).none? { |queued, _| queued.equal?(canvas) }
      end

      private

      def queuing(frame)
        frame.extend(QueuingFrame).tap { |extended| extended.queue = @queue }
      end
    end
  end
end
