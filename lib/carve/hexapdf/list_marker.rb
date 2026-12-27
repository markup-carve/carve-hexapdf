# frozen_string_literal: true

module Carve
  module Hexapdf
    # The text of an ordered list marker, as written: `iv.`, `b)`, `3.`.
    module ListMarker
      ROMAN = {
        1000 => "m", 900 => "cm", 500 => "d", 400 => "cd", 100 => "c", 90 => "xc",
        50 => "l", 40 => "xl", 10 => "x", 9 => "ix", 5 => "v", 4 => "iv", 1 => "i",
      }.freeze
      private_constant :ROMAN

      module_function

      def text(marker, number)
        "#{count(marker[:style].to_s, number)}#{marker[:delimiter] || '.'}"
      end

      # A number the style cannot write is a decimal one, as in a browser.
      def count(style, number)
        case style
        when "a" then number.positive? ? letters(number) : number.to_s
        when "i" then number.between?(1, 3999) ? roman(number) : number.to_s
        when "A", "I" then count(style.downcase, number).upcase
        else number.to_s
        end
      end

      # a to z, then aa, ab and so on.
      def letters(number)
        out = +""
        while number.positive?
          number, index = (number - 1).divmod(26)
          out.prepend(("a".ord + index).chr)
        end
        out
      end

      def roman(number)
        ROMAN.map do |value, digits|
          times, number = number.divmod(value)
          digits * times
        end.join
      end
    end
  end
end
