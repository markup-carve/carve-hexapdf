# frozen_string_literal: true

module Carve
  module Hexapdf
    # The source spelling of nodes that stay text because nothing resolved them.
    module SourceText
      INCLUDE_OPTIONS = %i[code lines region rows cols shift].freeze

      module_function

      # An unexpanded include as its directive (C2-H-133, C2-H-171).
      def include_directive(node)
        options = node[:options] || {}
        parts = [quoted_if(node[:path].to_s, /[ \t#@}"\u201C]/)]
        parts << "##{node[:section]}" if node[:section]
        parts.concat(INCLUDE_OPTIONS.filter_map { |name| include_option(name, options[name]) if options.key?(name) })
        "{{ #{[*parts, *node[:invalid]].join(' ')} }}"
      end

      # What follows the text of an unresolved reference (C2-H-085, C2-H-139).
      def reference_suffix(node)
        label = { "full" => "[#{node[:key]}]", "collapsed" => "[]" }[node[:refForm]]
        "#{label}#{attribute_block(node)}"
      end

      def include_option(name, value)
        case value
        when true then "@#{name}"
        when Array then "@#{name}:\"#{value.map { |part| escaped(part.to_s, /["\\,]/) }.join(',')}\""
        else "@#{name}:#{quoted_if(value.to_s, /[ \t@}]|\A["']/)}"
        end
      end

      def attribute_block(node)
        attrs = node[:attrs] || {}
        parts = []
        parts << "##{attrs[:id]}" if attrs[:id]
        parts.concat(Array(attrs[:classes]).map { |name| ".#{name}" })
        parts << ":#{node[:lang]}" if node[:lang]
        Array(attrs[:keyValues]).each do |key, value|
          parts << (value.to_s.empty? ? key : "#{key}=#{quoted_if(value.to_s, /[\s"'\\|}]/)}")
        end
        parts.empty? ? "" : "{#{parts.join(' ')}}"
      end

      def quoted_if(text, pattern)
        text.match?(pattern) ? quoted(text) : text
      end

      def quoted(text)
        "\"#{escaped(text, /["\\]/)}\""
      end

      def escaped(text, pattern)
        text.gsub(pattern) { |char| "\\#{char}" }
      end
    end
  end
end
