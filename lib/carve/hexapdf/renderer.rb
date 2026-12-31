# frozen_string_literal: true

require_relative "atomic_drawing"
require_relative "image_source"

require "stringio"

require_relative "anchors"
require_relative "cross_references"
require_relative "source_text"
require_relative "style_map"
require_relative "line_wrapping"
require_relative "list_marker"

module Carve
  module Hexapdf
    # Walks a Carve AST (as produced by +Carve.parse+) and draws it onto a
    # HexaPDF::Composer, producing a laid-out PDF document.
    #
    # Block nodes become HexaPDF boxes (text, list, table, container, image);
    # inline nodes become the multi-part styled "runs" that
    # HexaPDF::Composer#formatted_text consumes. Emphasis maps to font variants
    # and text decorations, inline code to a monospace font, links to a colored
    # run with a URI overlay.
    #
    # Math and diagram fences are rendered through optional +renderers:+
    # callables (which return image bytes); without a matching renderer they
    # degrade to their monospace source. The renderer never raises on an
    # unknown or unsupported node - it degrades to text/children so a document
    # always renders.
    class Renderer
      BLOCK_GAP = 8

      # Style properties this renderer consumes itself. They are not HexaPDF
      # style properties, and the style chain hands each of them down to its
      # nested keys: `table.caption` inherits `table`'s :cell_padding,
      # `figure.group.caption` inherits `figure.group`'s column properties.
      # Splatting one into a text box raises NoMethodError, which loses the
      # whole document, so a style destined for a text box drops them
      # (+text_style+). :box is dropped by +style_for+ already.
      RENDERER_PROPS = %i[
        cell_padding column_gap min_column_width title_margin
        definition_indent item_spacing content_indentation
      ].freeze

      # Code-fence languages that map to a diagram renderer key.
      DIAGRAM_LANGS = {
        "mermaid" => :mermaid,
        "dot" => :graphviz,
        "graphviz" => :graphviz,
        "chart" => :chart,
        "vega" => :chart,
      }.freeze

      # @param renderers [Hash] optional callables that turn a construct's
      #   source into raster image bytes (PNG/JPG). Keys:
      #   +:math+ -> callable(tex_string, display_bool);
      #   +:mermaid+/+:graphviz+/+:chart+ -> callable(source_string).
      #   Each callable returns the image bytes as a String, or a Hash with
      #   +:bytes+ and optional +:width+/+:height+ (points) to control the
      #   drawn size of high-DPI rasters. Any other return, or a missing key,
      #   degrades the construct to its source.
      def initialize(composer, base_font: nil, code_font: nil,
                     link_color: nil, highlight_color: nil, styles: nil, renderers: nil,
                     images: ImageSource.new)
        @c = composer.extend(AtomicDrawing)
        @images = images
        @layout = composer.document.layout
        @layout.style(:base, text_line_wrapping_algorithm: LineWrapping)
        @styles = StyleMap.new(style_sugar(base_font: base_font, code_font: code_font,
                                           link_color: link_color,
                                           highlight_color: highlight_color,
                                           styles: styles))
        @renderers = renderers || {}
        @anchors = Anchors.new({})
        @references = CrossReferences.new({})
        @drawable = {}
        @warned = {}
      end

      def render_document(doc)
        # Keys arrive as Symbols (symbolized JSON) while node :id is a String.
        @footnote_defs = collect_footnote_defs(doc)
        @footnotes = []
        @footnote_numbers = {}
        @inline_note_numbers = {}.compare_by_identity
        @notes_directive = place_footnotes(doc)
        @anchors = Anchors.new(doc)
        @references = CrossReferences.new(doc)
        Array(doc[:children]).each { |node| draw(node) { block(node, @c) } }
        draw({ children: note_bodies }) { render_footnotes(@c) } unless @notes_directive
        @anchors.finish(@c.document)
        @c
      end

      # HexaPDF raises when a box does not fit on an empty page, and Ruby when
      # blocks nest too deep. Such a block is drawn as its plain text.
      # Column widths can make a block fail that has room without them.
      def draw(node, &)
        noted = @footnotes.size
        budget = @references.budget
        @widths_used = false
        @c.atomically(&)
      rescue ::HexaPDF::Error, SystemStackError => e
        @footnotes.slice!(noted..)
        @references.budget = budget
        @footnote_numbers.delete_if { |_, number| number > noted }
        if @widths_used && !@ignore_widths && !@c.placed && e.is_a?(::HexaPDF::Error)
          return without_widths { draw(node, &) }
        end

        warn "carve-hexapdf: #{node[:type] || 'footnotes'} drawn as plain text: #{e.message}"
        text = plain_text(node)
        return if text.empty?

        font = DEFAULT_PLAIN_FONT
        @c.text(drawable_text(text, font), font: font, font_size: 10, margin: [0, 0, BLOCK_GAP])
      end

      def without_widths
        @ignore_widths = true
        yield
      ensure
        @ignore_widths = false
      end

      DEFAULT_PLAIN_FONT = "Times"
      private_constant :DEFAULT_PLAIN_FONT

      # Inlines whose text is not in a field +plain_text+ reads.
      PLAIN_INLINES = %w[autolink symbol emoji mention tag citation_group abbreviation caption_number].freeze
      private_constant :PLAIN_INLINES

      # Iterative, since the tree may be too deep to recurse into. The endnotes
      # have no type and are drawn last, so a note in one gets no number.
      def plain_text(node)
        numbered = !node[:type].nil?
        stack = [node]
        out = +""
        until stack.empty?
          item = stack.pop
          next if Anchors::UNDRAWN.include?(item[:type]) || (numbered && item[:type] == "footnote")

          if PLAIN_INLINES.include?(item[:type]) || (note_reference?(item) ? numbered : item[:type] == "xref")
            out << inline_runs([item]).map { |part| part[:text] }.join
            next
          end
          out << unnumbered_reference(item) if note_reference?(item) && item[:key]
          out << item[:href].to_s if item[:type] == "link" && Array(item[:children]).empty?
          out << (item[:value] || item[:alt] || item[:glyph]).to_s
          out << " " if %w[soft_break hard_break non_breaking_space paragraph cell_paragraph heading code_block line].include?(item[:type])
          stack.concat(plain_parts(item).reverse)
        end
        out.strip
      end

      def note_reference?(node)
        %w[footnote_ref inline_footnote].include?(node[:type]) || (node[:type] == "xref" && node[:namespace] == "footnote")
      end

      def unnumbered_reference(node)
        number = @footnote_numbers[node[:key].to_s]
        number ? "[#{number}]" : "[^#{node[:key]}]"
      end

      def plain_parts(node)
        body = node[:type].to_s.end_with?("_extension") ? extension_content(node) : node[:children]
        ruby = Array(node[:pairs]).flat_map { |pair| [*pair[:base], { value: "(" }, *pair[:annotation], { value: ")" }] }
        label = { value: " #{node[:groupLabel]} " } if node[:groupLabel]
        notes = note_bodies if node.equal?(@notes_directive)
        [node[:title], label, body, ruby, notes, node[:caption]].flat_map { |part| part.is_a?(Hash) ? [part] : Array(part) }.grep(Hash)
      end

      # ---- block dispatch ------------------------------------------------

      def block(node, target)
        @anchors.within(node) { draw_block(node, target) }
      end

      def draw_block(node, target)
        # 0.2 has no figure node: a caption belongs to the block it describes.
        return captioned(node, target) if node[:caption] && !%w[table figure_group].include?(node[:type])

        case node[:type]
        # A definition is RELOCATED, not rendered in place - it belongs in the
        # endnote section, which is what the HTML renderer does with it too.
        # Handled HERE rather than by filtering the root's children, because a
        # definition written inside a container stays inside it (the engines
        # differ on hoisting), and a root-level filter would render that one on
        # the page and again in the endnotes.
        when "footnote"         then nil
        when "heading"          then heading(node, target)
        when "paragraph"        then paragraph(node, target)
        when "code_block"       then code_block(node, target)
        when "list"             then list(node, target)
        when "block_quote"      then block_quote(node, target)
        when "table"            then table(node, target)
        when "thematic_break"   then thematic_break(node, target)
        when "div"              then div(node, target)
        when "admonition"       then admonition(node, target)
        when "directive"        then directive(node, target)
        when "definition_list"  then definition_list(node, target)
        when "figure_group"     then figure_group(node, target)
        when "line_block"       then line_block(node, target)
        when "section"          then Array(node[:children]).each { |ch| block(ch, target) }
        when "include"          then include_node(node, target)
        when "block_image", "image" then image_block(node, target)
        when "block_extension"  then container_of(extension_content(node), target)
        when "leaf_extension"   then emit_paragraph(node[:children], target)
        when "raw_block", "comment", "abbreviation_def", "snippet_definition", "citation_definition"
          # No meaningful PDF form - drop. Definitions render nothing (C2-H-214, C2-A-119).
        else
          if inline_children?(node[:children])
            emit_paragraph(node[:children], target)
          elsif node[:children]
            Array(node[:children]).each { |ch| block(ch, target) }
          end
        end
      end

      private

      def style_sugar(base_font:, code_font:, link_color:, highlight_color:, styles:)
        sugar = {}
        sugar["base"] = { font: base_font } unless base_font.nil?
        sugar["code"] = { font: code_font } unless code_font.nil?
        sugar["link"] = { fill_color: link_color } unless link_color.nil?
        sugar["highlight"] = { background_color: highlight_color } unless highlight_color.nil?
        return sugar if styles.nil?
        unless styles.respond_to?(:each_pair)
          raise ArgumentError, "styles must be a Hash-like object"
        end

        styles.each_pair.with_object(sugar) do |(key, value), out|
          key = key.to_s
          out[key] = (out[key] || {}).merge(value)
        end
      end

      # The default base font ("Times") matches HexaPDF's own default, so it is
      # stripped from block styles to keep default output identical to what the
      # composer would produce anyway; a USER-set font at any chain level
      # (including base) must survive into the block style.
      #
      # :box is a pseudo-property consumed only by sites that draw a surrounding
      # box (code blocks, quotes, admonitions, ...); everywhere else it would
      # crash HexaPDF's style handling, so it is stripped unless requested.
      def style_for(key, inherited_font: false, with_box: false)
        style = @styles.resolve(key).dup
        style.delete(:font) unless inherited_font || @styles.user_set_in_chain?(key, :font)
        style.delete(:box) unless with_box
        style
      end

      # A resolved style safe to splat into a HexaPDF text box: the renderer's
      # own properties are dropped, whether they were set on this key or
      # inherited from an ancestor of it (see RENDERER_PROPS).
      def text_style(key, inherited_font: false)
        style_for(key, inherited_font: inherited_font)
          .reject { |prop, _| RENDERER_PROPS.include?(prop) }
      end

      def heading(node, target)
        style = style_for("heading.#{node[:level]}")
        runs = inline_runs(node[:children], bold: true, font_family: style[:font])
        return if runs.empty?

        target.formatted_text(runs, **style)
      end

      def paragraph(node, target)
        children = Array(node[:children])
        # An image paragraph (C2-A `role: "image"`) draws its images as blocks.
        if node[:role] == "image" && children.all? { |ch| ch[:type] == "image" }
          return children.each { |image| image_block(image, target) }
        end
        # A paragraph that is only a display-math node becomes a centered image.
        if children.size == 1 && children.first[:type] == "math" && children.first[:display]
          return display_math(children.first, target)
        end

        emit_paragraph(children, target)
      end

      def emit_paragraph(children, target, **style)
        merged = style_for("paragraph").merge(style)
        runs = inline_runs(children, font_family: merged[:font])
        return if runs.empty?

        target.formatted_text(runs, **merged)
      end

      # A line without children ends a stanza (C2-A-069); each stanza is one
      # paragraph that keeps its line ends and indentation (C2-H-043).
      def line_block(node, target)
        lines = Array(node[:children]).select { |ch| ch[:type] == "line" }
        lines.chunk { |line| Array(line[:children]).any? || nil }.each do |_, stanza|
          emit_paragraph(stanza.flat_map { |line| [{ type: "hard_break" }, line_content(line)] }.drop(1), target)
        end
      end

      def line_content(line)
        children = line[:children].dup
        children.pop if children.last[:type] == "hard_break"
        # HexaPDF gives an empty line no height at the end of a text.
        children << { type: "non_breaking_space" } if children.empty?
        first, *rest = children
        first = first.merge(value: keep_indentation(first[:value].to_s, 4)) if first[:type] == "text"
        line.merge(children: [first, *rest])
      end

      # HexaPDF drops the white space that starts a line, but keeps no-break spaces.
      def keep_indentation(text, tab_width)
        text.gsub(/^[ \t]+/) do |lead|
          NBSP * lead.each_char.inject(0) { |col, ch| ch == "\t" ? (col / tab_width + 1) * tab_width : col + 1 }
        end
      end

      def code_block(node, target)
        lang = node[:syntax].to_s.downcase
        if (key = DIAGRAM_LANGS[lang]) && (image = call_renderer(key, node[:value].to_s))
          return rendered_image(image, target)
        end

        content = resolve_nbsp(node[:value]).chomp
        indented = keep_indentation(content, 8)
        style = style_for("code.block", inherited_font: true, with_box: true)
        box = style.delete(:box)
        target.text(drawable_text(indented, style[:font] || code_font, fallback: content), **style, **anchor_style,
                    box_style: box && { text_line_wrapping_algorithm: LineWrapping, **box })
      end

      def list(node, target)
        # The list box is structural: item text styling flows through the
        # paragraph chain, and Composer#list rejects text keywords (:font,
        # :font_size, ...) that the chain inherits from base - whitelist.
        style = style_for("list").slice(:item_spacing, :content_indentation)
        items = Array(node[:children])
        marker_info = node[:marker] || {}
        ordered = marker_info[:kind] == "ordered"
        tasks = items.map { |it| "[#{it[:task][:mark].to_s.downcase.ljust(1)}]" if it[:task] }
        start = marker_info[:start] || 1
        if ordered
          style[:content_indentation] = [style[:content_indentation] || 20, marker_width(marker_info, start, items.size)].max
        end
        marker = if ordered
                   ->(doc, list_box, index) { marker_box(doc, ListMarker.text(marker_info, list_box.start_number + index)) }
                 elsif tasks.any?
                   # Standard PDF fonts have no checkbox glyphs; draw an ASCII
                   # checkbox in the marker column so item text (and nested
                   # lists) align like any other list.
                   font = style_for("paragraph", inherited_font: true)[:font] || "Times"
                   ->(doc, list_box, index) do
                     # A list split across pages continues in a box whose
                     # start_number is advanced by the items already drawn;
                     # index alone is relative to that split remainder.
                     box = tasks[list_box.start_number - start + index]
                     next doc.layout.text_box(box, font: font, font_size: 10) if box

                     marker_box(doc, "\u2022")
                   end
                 else
                   :disc
                 end

        target.list(**style, marker_type: marker, start_number: start) do |list_box|
          items.each_with_index do |item, index|
            children = Array(item[:children])
            children = with_task_box(children, tasks[index]) if ordered && tasks[index]
            list_box.container do |cell|
              @anchors.within(item) { children.each { |ch| block(ch, cell) } }
            end
          end
        end
      end

      def marker_box(doc, text)
        doc.layout.text_box(text, font: "Times", font_size: 10, text_align: :right, padding: [0, 5, 0, 0])
      end

      # The marker column that keeps the widest marker on one line: the font
      # size and right padding of +marker_box+, and room for rounding.
      def marker_width(marker, start, count)
        glyphs = Hash.new { |widths, char| widths[char] = @layout.text_fragments(char, font: "Times", font_size: 10).sum(&:width) }
        (start...start + count).map { |number| ListMarker.text(marker, number).each_char.sum { |char| glyphs[char] } }.max.to_f + 5.1
      end

      # The marker column of an ordered task holds its number (C2-H-032).
      def with_task_box(children, box)
        text = { type: "text", value: "#{box} " }
        first, *rest = children
        unless first && first[:type] == "paragraph" && !first[:role]
          return [{ type: "paragraph", children: [text] }, *children]
        end

        [first.merge(children: [text, *first[:children]]), *rest]
      end

      def block_quote(node, target)
        target.container(style: style_for("quote", with_box: true)[:box]) do |cont|
          Array(node[:children]).each { |ch| block(ch, cont) }
        end
      end

      def div(node, target)
        return container_of(node[:children], target) unless opener_text?(node)

        target.container(style: { margin: [0, 0, BLOCK_GAP] }) do |cont|
          opener_text(node[:title], node[:groupLabel], cont, margin: [0, 0, 2])
          Array(node[:children]).each { |ch| block(ch, cont) }
        end
      end

      # A directive that places nothing is drawn as a div (C2-H-158), without a
      # container, since a page break in its body needs the page.
      def directive(node, target)
        if node.equal?(@notes_directive)
          Array(node[:children]).each { |ch| block(ch, target) }
          return render_footnotes(target, node)
        end
        return Array(node[:children]).each { |ch| block(ch, target) } unless opener_text?(node)

        with_first_block(node[:children], target) do |cont|
          opener_text(node[:title], node[:groupLabel], cont, margin: [0, 0, 2])
        end
      end

      # Whether the block may start a page, which works outside a box only.
      def page_break?(node)
        return Array(node[:children]).any? { |child| page_break?(child) } unless node[:type] == "thematic_break"

        attrs = node[:attrs]
        attrs.is_a?(Hash) && Array(attrs[:classes]).map(&:to_s).include?("page-break")
      end

      # Draws what the caller yields and then the blocks, the first of them on
      # the same page if it has room there.
      def with_first_block(blocks, target, style: nil)
        first, *rest = blocks
        if first.nil? || page_break?(first)
          yield target
          return Array(blocks).each { |blk| block(blk, target) }
        end

        group = ::HexaPDF::Document::Layout::ChildrenCollector.collect(@layout) do |cont|
          yield cont
          block(first, cont)
        end
        emit_box(keep_together(group, style: style), target)
        rest.each { |blk| block(blk, target) }
      end

      def opener_text?(node)
        Array(node[:title]).any? || !node[:groupLabel].to_s.empty?
      end

      # The quoted title and the bracket label of an opener, before the body
      # (C2-H-154, C2-H-157).
      def opener_text(title, label, target, font_family: nil, **style)
        label = label.to_s.empty? ? [] : [{ type: "text", value: label.to_s }]
        [Array(title), label].reject(&:empty?).each do |inlines|
          target.formatted_text(inline_runs(inlines, bold: true, font_family: font_family), **style)
        end
      end

      def container_of(children, target)
        target.container(style: { margin: [0, 0, BLOCK_GAP] }) do |cont|
          Array(children).each { |ch| block(ch, cont) }
        end
      end

      def admonition(node, target)
        kind = node[:kind].to_s
        key = kind.empty? || kind.include?(".") ? "admonition" : "admonition.#{kind}"
        style = style_for(key, with_box: true)
        target.container(style: style[:box]) do |cont|
          title = node[:title] && !node[:title].empty? ? node[:title] : [{ type: "text", value: node[:kind].to_s.capitalize }]
          opener_text(title, node[:groupLabel], cont, font_family: style[:font], margin: style[:title_margin])
          Array(node[:children]).each { |ch| block(ch, cont) }
        end
      end

      def definition_list(node, target)
        style = style_for("definition_list", with_box: true)
        target.container(style: style[:box]) do |cont|
          # `children` is a flat run of definition_term / definition_description
          # nodes, not term/definition pairs.
          Array(node[:children]).each do |item|
            @anchors.within(item) do
              case item[:type]
              when "definition_term"
                cont.formatted_text(inline_runs(item[:children], bold: true), margin: [2, 0, 1])
              when "definition_description"
                cont.container(style: { padding: [0, 0, 0, style[:definition_indent]] }) do |dcont|
                  Array(item[:children]).each { |ch| block(ch, dcont) }
                end
              end
            end
          end
        end
      end

      # A captioned block: the block as it stands, then its caption.
      def captioned(node, target)
        block(node.reject { |key, _| key == :caption }, target)
        caption = caption_inlines(node[:caption])
        return if caption.empty?

        style = text_style("figure.caption")
        target.formatted_text(inline_runs(caption, italic: true, font_family: style[:font]), **style)
      end

      # A caption node holds blocks; a caption line is drawn from their inlines.
      def caption_inlines(caption)
        return [] unless caption.is_a?(Hash)

        Array(caption[:children]).each_with_index.flat_map do |blk, index|
          lead = index.positive? ? [{ type: "text", value: " " }] : []
          lead + (blk[:type] == "paragraph" ? Array(blk[:children]) : [])
        end
      end

      # An expanded include stands for its blocks; an unexpanded one is the
      # directive as text, as the HTML writer renders it (C2-N-070).
      def include_node(node, target)
        if node[:children]
          Array(node[:children]).each { |ch| block(ch, target) }
        else
          emit_paragraph([{ type: "text", value: SourceText.include_directive(node) }], target)
        end
      end

      def extension_content(node) = CrossReferences.extension_content(node)

      # A composite figure (PART 9 section 4c) is ONE float. Its panels, the
      # stray content preserved between them and the group caption are laid out
      # as a single box that a page break may not enter, so the caption cannot
      # be stranded from the panels it numbers, nor a panel from its own
      # caption.
      #
      # PANELS ARE THE CAPTIONED CHILDREN (an image paragraph, a table), in
      # source order; every other child is plain group content and is drawn IN
      # PLACE between them.
      # Nothing here re-attaches or drops it.
      #
      # THE GROUP CAPTION IS ALREADY NUMBERED when it arrives: the number is a
      # `caption_number` inline the engine resolved, and a `#` placeholder in a
      # PANEL caption stayed literal because a panel draws nothing from the
      # document sequence. Neither is this renderer's decision.
      def figure_group(node, target)
        style = style_for("figure.group", with_box: true)
        panels = ::HexaPDF::Document::Layout::ChildrenCollector.collect(@layout) do |cont|
          Array(node[:children]).each do |child|
            if child[:type] == "table" || child[:caption]
              panel(child, cont)
            else
              block(child, cont)
            end
          end
        end
        columns = column_count(node, style)
        body = if columns > 1
                 [@layout.box(:column, children: panels, columns: columns, gaps: style[:column_gap])]
               else
                 panels
               end
        caption = caption_inlines(node[:caption])
        body += [group_caption_box(caption)] unless caption.empty?
        emit_box(keep_together(body, style: style[:box]), target)
      end

      # A panel keeps its host and its own caption on one page too - a caption
      # that says "(a)" is worth nothing on the page after its image. A `table`
      # panel keeps the table's own caption, which the table renderer draws;
      # the panel wrapper adds nothing to it.
      def panel(node, target)
        children = ::HexaPDF::Document::Layout::ChildrenCollector.collect(@layout) do |cont|
          @anchors.within(node) { node[:type] == "table" ? table(node, cont) : captioned(node, cont) }
        end
        emit_box(keep_together(children), target)
      end

      def group_caption_box(caption)
        style = text_style("figure.group.caption")
        @layout.formatted_text_box(inline_runs(caption, bold: true, font_family: style[:font]),
                                   **style)
      end

      # `.columns-N` from the attribute line is a LAYOUT HINT, not content: it
      # is honored when the page is wide enough to give every column
      # +min_column_width+, and ignored in favor of a stack when it is not. The
      # panels render either way, in source order, so no hint can cost the
      # document a panel.
      def column_count(node, style)
        attrs = node[:attrs]
        classes = attrs.is_a?(Hash) ? Array(attrs[:classes]) : []
        hint = classes.filter_map { |c| c.to_s[/\Acolumns-(\d+)\z/, 1] }.last
        return 1 if hint.nil?

        count = hint.to_i
        return 1 if count < 2

        gaps = style[:column_gap].to_f * (count - 1)
        return 1 if (@c.frame.width - gaps) / count < style[:min_column_width].to_f

        count
      end

      # A non-splitable box that does not fit even an empty page does not
      # degrade - HexaPDF raises "Box didn't fit multiple times", which loses
      # the WHOLE document over one oversized figure. So the box is fitted
      # against a full page first, and a group that cannot be kept together is
      # allowed to split instead: page breaks inside it, panels still in source
      # order, which is what splitting a container box preserves.
      def keep_together(children, style: nil)
        box = @layout.box(:container, children: children, splitable: false, style: style || {})
        return box if fits_on_a_page?(box)

        @layout.box(:container, children: children, splitable: true, style: style || {})
      end

      def fits_on_a_page?(box)
        width = @c.frame.width
        height = @c.frame.height
        box.fit(width, height, ::HexaPDF::Layout::Frame.new(0, 0, width, height, context: @c.frame.context)).success?
      rescue StandardError
        false
      end

      # +target+ is the composer at the top level and a children collector
      # inside any container; only the former draws.
      def emit_box(box, target)
        target.respond_to?(:draw_box) ? target.draw_box(box) : target << box
      end

      def image_block(node, target)
        return emit_paragraph([node], target) if unresolved_reference?(node)

        image = load_image(@images.resolve(node[:src].to_s), node[:src])
        if image
          target.image(image, **style_for("image"), **anchor_style)
        else
          alt = resolve_nbsp(node[:alt])
          alt = "[image: #{node[:src]}]" if alt.empty?
          font = [base_font, { variant: :italic }]
          target.formatted_text([{ text: drawable_text(alt, font), font: font, **anchor_style }],
                                margin: [0, 0, BLOCK_GAP])
        end
      end

      def display_math(node, target)
        if (image = call_renderer(:math, node[:value].to_s, true))
          return rendered_image(image, target, align: :center)
        end

        style = style_for("math", with_box: true)
        box = style.delete(:box)
        style[:font] ||= code_font
        target.text(drawable_text(node[:value].to_s, style[:font]), **style, **anchor_style,
                    text_align: :center, box_style: box)
      end

      # `{.page-break}` on `***` is the page-break convention (carve#6793). Only
      # the composer can start a page; inside a container the break draws
      # nothing, and on a page with nothing on it yet it adds no blank page.
      def thematic_break(node, target)
        if page_break?(node)
          target.new_page if target.respond_to?(:new_page) && !target.page_empty?
          return
        end

        style = style_for("thematic_break")
        height = style.delete(:height)
        target.box(:base, height: height, style: style.merge(anchor_style))
      end

      # The image as a PDF object, or nil with a warning for a file or data: URI
      # HexaPDF cannot read (SVG, WebP, a damaged file).
      def load_image(source, src)
        return unless source
        raise ::HexaPDF::Error, "incomplete PNG data" if ImageSource.truncated_png?(source)

        @c.document.images.add(source)
      rescue StandardError => e
        warn "carve-hexapdf: image not drawn, #{e.message}: #{src.to_s[0, 80].inspect}"
        nil
      end

      # Draw the image of a renderer callable as a block. :width/:height are box constructor arguments in HexaPDF,
      # not style properties.
      def rendered_image(img, target, align: nil)
        style = style_for("image").merge(anchor_style)
        style[:align] = align if align
        opts = { style: style }
        opts[:width] = img[:width] if img[:width]
        opts[:height] = img[:height] if img[:height]
        target.image(img[:image], **opts)
      end

      # ---- tables (with row/col spans) -----------------------------------

      # The rows of a table and the number in its head group (C2-A table).
      def table_rows(node)
        rows = []
        head = 0
        Array(node[:children]).each do |group|
          Array(group[:children]).each do |row|
            next unless row[:type] == "table_row"

            rows << row
            head += 1 if group[:type] == "table_head"
          end
        end
        [rows, head]
      end

      def table(node, target)
        rows, head_rows = table_rows(node)
        resolved = fill_rows(resolve_spans(rows))
        return if resolved.empty? || resolved.all?(&:empty?)

        # HexaPDF repeats one header row, and not one whose cell spans into the body.
        # A table of header rows only has no body for it to repeat above.
        header_count = head_rows.positive? && resolved.size > 1 && resolved.first.none? { |o| o[:row_span] > 1 } ? 1 : 0
        table_style = style_for("table")
        header_style = style_for("table.header")
        columns = column_alignments(node)

        body = rows.zip(resolved).each_with_index.map do |(row_node, row), index|
          cells = @anchors.within(row_node) { row.map { |o| table_cell(o, table_style, header_style, columns) } }
          index < header_count ? cells : cells.map(&:call)
        end
        # HexaPDF asks for the header on every page, and a box holds its place on one page.
        header_cells = body.shift if header_count.positive?
        header = header_cells && ->(_t) { [header_cells.map(&:call)] }

        # A cell of fixed height can fail in a narrow column when it is drawn, too late to go back.
        widths = column_widths(node, resolved) unless table_style[:height] || header_style[:height]
        target.table(body, header: header, column_widths: widths, margin: table_style[:margin])
        caption = caption_inlines(node[:caption])
        return if caption.empty?

        style = text_style("table.caption")
        target.formatted_text(inline_runs(caption, italic: true, font_family: style[:font]), **style)
      end

      # Returns a callable that makes a new box each time.
      def table_cell(origin, table_style, header_style, columns)
        cell_style = origin[:header] ? table_style.merge(header_style) : table_style
        runs = @anchors.within(origin[:cell]) do
          inline_runs(cell_inlines(origin[:cell]), bold: origin[:header], font_family: cell_style[:font])
        end
        runs = [{ text: "" }] if runs.empty?
        # :margin belongs to the table box, :cell_padding is our pseudo-prop.
        box_opts = cell_style.except(:margin, :cell_padding, :box)
        box_opts[:padding] = cell_style[:cell_padding]
        column = columns[origin[:col]] || {}
        align = origin[:cell][:align] || column[:align]
        box_opts[:text_align] = CELL_ALIGN[align] if CELL_ALIGN.key?(align)
        spans = origin.slice(:col_span, :row_span).select { |_, count| count > 1 }
        # HexaPDF empties the runs it gets and adds to their arrays.
        lambda do
          copies = runs.map { |run| run.transform_values { |value| value.is_a?(Array) ? value.dup : value } }
          { content: @layout.formatted_text_box(copies, **box_opts), **spans }
        end
      end

      # A width is a share of the table width (C2-B-212), which HexaPDF takes as
      # a negative number. Columns without one split what is left.
      def column_widths(node, rows)
        widths = Array(node[:columns]).map { |column| (column || {})[:width] }
        return if widths.none? || @ignore_widths

        @widths_used = true
        widths = Array.new(rows.flatten.map { |o| o[:col] + o[:col_span] }.max) { |col| widths[col] }
        rest = (1 - widths.compact.sum) / [widths.count(nil), 1].max.to_f
        shares = widths.map { |width| width || [rest, 0].max }
        total = shares.sum
        shares.map! { |share| share / total }
        least = [MIN_COLUMN_SHARE, 1.0 / shares.size].min
        raise_narrow(shares, least).map(&:-@)
      end

      # Raising one column takes room from the others, which can get too narrow
      # in turn.
      def raise_narrow(shares, least)
        fixed = shares.map { |share| share < least }
        loop do
          wide = shares.each_index.reject { |col| fixed[col] }
          return shares.map { least } if wide.empty?

          room = (1 - (shares.size - wide.size) * least) / wide.sum { |col| shares[col] }
          narrow = wide.select { |col| shares[col] * room < least }
          return shares.each_with_index.map { |share, col| fixed[col] ? least : share * room } if narrow.empty?

          narrow.each { |col| fixed[col] = true }
        end
      end

      # Room for a character of the default font on common page sizes.
      MIN_COLUMN_SHARE = 0.07

      # A cell holds cell paragraphs (or blocks); a table cell draws one run of
      # their inlines.
      def cell_inlines(cell)
        Array(cell[:children]).each_with_index.flat_map do |blk, index|
          lead = index.positive? ? [{ type: "text", value: " " }] : []
          lead + (%w[cell_paragraph paragraph].include?(blk[:type]) ? Array(blk[:children]) : [blk])
        end
      end

      CELL_ALIGN = { "left" => :left, "center" => :center, "right" => :right }.freeze

      # A cell without its own alignment inherits its column's: the table's
      # `columns` metadata, overridden by the head rows (the HTML `thead`), a
      # later row winning. Any other cell's alignment is local. The head is the
      # table's head group.
      # Vertical alignment is not drawn: `text_valign` overflows a table cell.
      def column_alignments(node)
        columns = Array(node[:columns]).map { |c| { align: (c || {})[:align] || (c || {})[:resolvedAlign] }.compact }
        rows, head_rows = table_rows(node)
        rows.first(head_rows).each do |row|
          Array(row[:children]).each_with_index do |cell, col|
            next if cell[:span]

            (columns[col] ||= {})[:align] = cell[:align] if cell[:align]
          end
        end
        columns
      end

      # Resolve Carve's explicit span markers (a `<` cell = merge left, a `^`
      # cell = merge up) into per-cell col_span / row_span counts, returning
      # rows of originator hashes {cell:, header:, col:, col_span:, row_span:} with
      # marker cells dropped. Every covered grid position is explicit in Carve,
      # so a cell's column index equals its position in the row.
      def resolve_spans(rows)
        col_owner = {} # column index => originator hash currently owning it
        out = []
        rows.each do |row|
          emitted = []
          last = nil
          bumped = {} # originators already row-extended in THIS row (by object id)
          Array(row[:children]).each_with_index do |cell, col|
            case cell[:span]
            when "colspan"
              owner = last || col_owner[col - 1]
              if owner
                owner[:col_span] += 1
                col_owner[col] = owner
              else
                # A leading marker has no cell to extend. Keep its grid slot
                # so the table has a drawable cell in this row.
                o = { cell: cell, header: cell[:header], col: col, col_span: 1, row_span: 1 }
                emitted << o
                last = o
                col_owner[col] = o
              end
            when "rowspan"
              owner = col_owner[col]
              # A multi-column cell has one `^` per covered column on the next
              # row; count the downward extension only once per originator.
              if owner && !bumped[owner.object_id]
                owner[:row_span] += 1
                bumped[owner.object_id] = true
              end
              if owner.nil?
                o = { cell: cell, header: cell[:header], col: col, col_span: 1, row_span: 1 }
                emitted << o
                col_owner[col] = o
              end
              # A valid owner's slot remains available for further `^` rows.
            else
              o = { cell: cell, header: cell[:header], col: col, col_span: 1, row_span: 1 }
              emitted << o
              last = o
              col_owner[col] = o
            end
          end
          out << emitted
        end
        out
      end

      # HexaPDF needs a cell in every column; a CSV table may have short rows.
      def fill_rows(rows)
        width = rows.flatten.map { |o| o[:col] + o[:col_span] }.max.to_i
        taken = rows.map { [] }
        rows.each_with_index do |row, index|
          row.each { |o| taken[index, o[:row_span]].each { |cols| cols.concat((o[:col]...o[:col] + o[:col_span]).to_a) } }
        end
        rows.each_with_index.map do |row, index|
          blanks = ((0...width).to_a - taken[index]).map { |col| { cell: {}, header: false, col: col, col_span: 1, row_span: 1 } }
          (row + blanks).sort_by { |o| o[:col] }
        end
      end

      # ---- inline flattening ---------------------------------------------

      def inline_runs(nodes, **ctx)
        out = []
        Array(nodes).each { |n| emit_inline(n, ctx, out) }
        out
      end

      def emit_inline(node, ctx, out)
        @anchors.within(node) { draw_inline(node, ctx, out) }
      end

      def draw_inline(node, ctx, out)
        case node[:type]
        when "text"       then out << run(node[:value].to_s, ctx)
        when "soft_break" then out << run(" ", ctx)
        when "hard_break" then out << { text: "\n" }
        when "non_breaking_space" then out << run(NBSP, ctx, fallback: " ")
        # Each emphasis sort is its OWN node type. They used to be one
        # `emphasis` node carrying a `kind`, so a profile could not deny bold
        # while allowing italic and nothing could name them apart (carve-rb#32).
        # Matching only `emphasis` meant `*bold*` fell through to the default
        # branch: the text still rendered, in the regular face, with nothing to
        # report.
        when "strong", "emphasis", "underline", "strike",
             "superscript", "subscript", "highlight"
          emit_children(node, emphasis_ctx(ctx, node), out)
        when "span"       then emit_children(node, ctx, out)
        when "code"       then out << run(node[:value].to_s, ctx.merge(code: true))
        when "math"       then inline_math(node, ctx, out)
        when "link"
          lctx = link_ctx(ctx, node)
          if unresolved_reference?(node)
            out << run("[", ctx)
            emit_children(node, ctx, out)
            out << run("]#{SourceText.reference_suffix(node)}", ctx)
          elsif node[:children] && !node[:children].empty?
            node[:children].each { |c| emit_inline(c, lctx, out) }
          else
            out << run(node[:href].to_s, lctx)
          end
        when "autolink" then out << run((node[:text] || node[:href]).to_s, link_ctx(ctx, node))
        when "image"    then inline_image(node, ctx, out)
        # `symbol` is what `:name:` publishes now; `emoji` was its name before
        # the rename and is still accepted, the same way the footnote arm below
        # still accepts `footnote`. Both print the shortcode, which is what the
        # reference engine's plain-text target does with an unresolved one.
        when "symbol", "emoji" then out << run(":#{node[:name]}:", ctx)
        # The inline literal of PART 9 section 27 - a code span with the wrapper
        # dropped. There is no wrapper in a PDF text run, so what is left is the
        # content, unstyled: carve-js renders `A !`raw span` B` as `A raw span B`
        # in plain text.
        when "literal_inline" then out << run(node[:value].to_s, ctx)
        # The number in "Figure 1:". Without this the caption renders without it.
        when "caption_number" then out << run(node[:n].to_s, ctx)
        # `:name[content]` - the content is an inline array, and the extension's
        # own presentation has no PDF form, so emit what it wraps. carve-js
        # renders `:kbd[Ctrl]` as `Ctrl` in plain text.
        when "inline_extension" then inline_extension(node, ctx, out)
        when "mention"  then out << run(node[:label] || "@#{node[:target]}", ctx)
        when "tag"      then out << run("##{node[:name]}", ctx)
        # `footnote_ref` is `[^label]` and `inline_footnote` is `^[body]`.
        # Both used to publish as `footnote`, which is the BLOCK definition's
        # type - one identifier for three constructs, so nothing could tell them
        # apart (carve-rb#19). The old name is still accepted: a tree stored by
        # an older version can still be rendered.
        when "footnote_ref", "inline_footnote"
          footnote_reference(node, ctx, out)
        when "citation_group" then out << run(node[:raw].to_s, ctx)
        when "abbreviation"   then out << run(node[:key].to_s, ctx)
        # A cross-reference (`</#id>`). A resolved one carries `href` and draws
        # as a link over the text of its target; an unresolved one has no `href`
        # and is drawn in its source spelling, as the HTML writer renders it.
        when "xref"
          if node[:namespace] == "footnote"
            footnote_reference(node, ctx, out)
          elsif node[:href].to_s.empty?
            out << run("</##{node[:key]}>", ctx)
          else
            # One run, since HexaPDF makes a link of each.
            runs = inline_runs(@references.inlines(node), **link_ctx(ctx, node))
            out << (runs.find { |part| !part[:text].empty? } || runs.first).merge(text: runs.map { |part| part[:text] }.join)
          end
        when "insert" then emit_children(node, ctx.merge(underline: true), out)
        when "delete" then emit_children(node, ctx.merge(strike: true), out)
        when "ruby"
          Array(node[:pairs]).each do |pair|
            Array(pair[:base]).each { |part| emit_inline(part, ctx, out) }
            out << run("(", ctx)
            Array(pair[:annotation]).each { |part| emit_inline(part, ctx, out) }
            out << run(")", ctx)
          end
        when "smart_punctuation"
          out << run(smart_punctuation_text(node), ctx, fallback: node[:source])
        when "raw_inline", "critic_comment"
          # No safe PDF form - drop.
        else
          emit_children(node, ctx, out) if node[:children]
        end
      end

      # A link inside link text is unwrapped (C2-A-111), so the outer one stays.
      def link_ctx(ctx, node)
        ctx[:link] ? ctx : ctx.merge(link: node[:href].to_s)
      end

      # A missing destination is unresolved, an empty one is not (C2-A-107).
      def unresolved_reference?(node)
        node[:refForm] && node[node[:type] == "image" ? :src : :href].nil?
      end

      # A reference without a definition is drawn in its source spelling.
      def footnote_reference(node, ctx, out)
        number = register_footnote(node)
        out << (number ? run("[#{number}]", ctx.merge(super: true)) : run("[^#{node[:key]}]", ctx))
      end

      # Canonical glyph per smart-typography kind (Carve spec PART 9 section 8).
      # Quote kinds are deliberately absent: their glyph is locale-dependent and
      # is resolved during parsing, so the node carries it.
      SMART_PUNCTUATION_GLYPHS = {
        "ellipsis" => "\u{2026}",
        "em_dash" => "\u{2014}",
        "en_dash" => "\u{2013}",
        "left_right_arrow" => "\u{2194}",
        "rightwards_arrow" => "\u{2192}",
        "leftwards_arrow" => "\u{2190}",
        "rightwards_double_arrow" => "\u{21D2}",
        "less_than_or_equal" => "\u{2264}",
        "greater_than_or_equal" => "\u{2265}",
        "not_equal" => "\u{2260}",
        "plus_minus" => "\u{00B1}",
        "copyright" => "\u{00A9}",
        "registered" => "\u{00AE}",
        "trademark" => "\u{2122}"
      }.freeze

      # A typographic substitution is its own node rather than text (spec PART 9
      # section 8), carrying the resolved kind AND the author's source run.
      #
      # Before this existed here, the node fell through to the else branch,
      # which emits children - and this node has none - so every quote,
      # apostrophe, dash and ellipsis vanished from the rendered PDF with no
      # error. That is why the resolution order matters: prefer the glyph the
      # parser fixed (quotes are locale-dependent), then the kind table, and
      # only fall back to the author's source run if a future kind arrives that
      # this table does not know. Dropping to source text renders three dots
      # instead of an ellipsis, which is wrong but visible; dropping the node
      # renders nothing, which is not.
      def smart_punctuation_text(node)
        glyph = node[:glyph]
        return glyph.to_s unless glyph.nil? || glyph.to_s.empty?

        SMART_PUNCTUATION_GLYPHS.fetch(node[:kind].to_s) { node[:source].to_s }
      end

      def emit_children(node, ctx, out)
        Array(node[:children]).each { |c| emit_inline(c, ctx, out) }
      end

      # Styling for one emphasis node.
      #
      # `/*both*/` is a single `strong` node carrying `boldItalic`, not a
      # `strong` wrapping an `emphasis`, so the italic has to be read off the
      # flag rather than inferred from nesting.
      #
      # The legacy `kind` spelling is still honoured, so a tree stored by an
      # older version renders the same.
      def emphasis_ctx(ctx, node)
        case node[:kind] || node[:type]
        when "strong"
          styled = ctx.merge(bold: true)
          node[:boldItalic] ? styled.merge(italic: true) : styled
        when "emphasis", "italic" then ctx.merge(italic: true)
        when "bold-italic"        then ctx.merge(bold: true, italic: true)
        when "underline"          then ctx.merge(underline: true)
        when "strike"             then ctx.merge(strike: true)
        when "superscript", "super" then ctx.merge(super: true)
        when "subscript", "sub"     then ctx.merge(sub: true)
        when "highlight"          then ctx.merge(highlight: true)
        else ctx
        end
      end

      # Build one formatted-text run hash for +text+ under styling +ctx+.
      # `:name[content]` - the extension's own presentation has no PDF form, so
      # emit what it wraps, or the fallback it promised when it wraps nothing.
      def inline_extension(node, ctx, out)
        emit_children({ children: extension_content(node) }, ctx, out)
      end

      # U+E000 STANDS FOR a no-break space the parser resolved - from an escaped
      # space (`a\ b`) or from a line block's preserved indentation (PART 9
      # section 23). PART 12 is explicit that a consumer maps it to its target's
      # no-break space, or to an ordinary space where the target has none, and
      # MUST NOT emit it.
      #
      # A PDF has one, so it maps to U+00A0. Emitting the sentinel is not merely
      # wrong here: the default Type1 font has no glyph for a private-use
      # codepoint, so `a\ b` raised HexaPDF::MissingGlyphError and rendered
      # nothing at all (carve-hexapdf#14).
      RESOLVED_NBSP = "\u{E000}"
      NBSP = "\u{00A0}"

      def resolve_nbsp(text)
        text.to_s.gsub(RESOLVED_NBSP, NBSP)
      end

      # +fallback+ is the author's spelling of the same text, drawn instead when
      # the run font cannot draw +text+ (a smart-typography glyph).
      def run(text, ctx, fallback: nil)
        item = { text: resolve_nbsp(text) }
        if ctx[:code]
          # :box is a block-level pseudo-property (e.g. inherited from a user
          # "code" entry meant for code.block); HexaPDF would read a run :box
          # as an inline box spec and crash.
          item.merge!(@styles.resolve("code.inline").except(:box))
        elsif ctx[:bold] || ctx[:italic]
          variant = if ctx[:bold] && ctx[:italic]
                      :bold_italic
                    elsif ctx[:bold]
                      :bold
                    else
                      :italic
                    end
          item[:font] = [ctx[:font_family] || base_font, { variant: variant }]
        end
        item[:underline] = true if ctx[:underline]
        item[:strikeout] = true if ctx[:strike]
        item[:superscript] = true if ctx[:super]
        item[:subscript] = true if ctx[:sub]
        highlight(item) if ctx[:highlight]
        add_link(item, ctx[:link]) if ctx[:link] && !ctx[:link].empty?
        item.merge!(anchor_style) { |_, own, anchor| own + anchor } unless item[:text].empty?
        font = item[:font] || ctx[:font_family] || base_font
        item[:text] = drawable_text(item[:text], font, fallback: fallback)
        item
      end

      # HexaPDF draws a background for boxes only, so the run gets it as an underlay.
      def highlight(item)
        style = run_style("highlight")
        color = style[:background_color]
        item.merge!(style.except(:background_color))
        return unless color

        alpha = style[:background_alpha] || 1
        background = lambda do |canvas, text|
          canvas.opacity(fill_alpha: alpha).fill_color(color).rectangle(0, 0, text.width, text.y_max - text.y_min).fill
        end
        item[:underlays] = [background, *item[:underlays]]
      end

      # A `#id` link jumps inside the PDF. One whose id the document does not
      # have is drawn as plain text, since a click on it would go nowhere.
      def add_link(item, href)
        layer = link_layer(href)
        return unless layer

        item.merge!(run_style("link")) { |key, own, link| key == :underlays ? Array(own) | Array(link) : link }
        # A new array, since HexaPDF adds to the one the style shares.
        item[:overlays] = [*item[:overlays], layer]
      end

      def link_layer(href)
        name = Anchors.fragment(href)
        return [:link, { uri: href }] unless name

        [:link, { dest: Anchors.destination(name) }] if @anchors.target?(name)
      end

      # HexaPDF takes the style of an inline box under its own key.
      def inline_box_style(ctx)
        style = anchor_style
        layer = link_layer(ctx[:link]) unless ctx[:link].to_s.empty?
        style = style.merge(overlays: [layer]) if layer
        style.empty? ? {} : { style: style }
      end

      def anchor_style
        underlays = @anchors.take
        underlays ? { underlays: underlays } : {}
      end

      # A character the font cannot encode raises inside HexaPDF and loses the
      # whole document (carve-hexapdf#70). That is either a missing glyph (CJK
      # in Times) or a glyph the font's encoding cannot reach (standard Type1
      # Times has `lessequal`, WinAnsi has no slot for it).
      def drawable_text(text, font, fallback: nil)
        wrapper = font_wrapper(font)
        return text if wrapper.nil? || text.each_char.all? { |ch| drawable?(wrapper, ch) }

        if fallback && fallback.to_s.each_char.all? { |ch| drawable?(wrapper, ch) }
          return fallback.to_s
        end

        text.each_char.map do |ch|
          next ch if drawable?(wrapper, ch)

          warn_missing_glyph(wrapper, ch)
          drawable?(wrapper, REPLACEMENT) ? REPLACEMENT : ""
        end.join
      end

      REPLACEMENT = "?"

      def font_wrapper(font)
        return font if font.respond_to?(:decode_codepoint)

        name, opts = font.is_a?(Array) ? font : [font, {}]
        return name if name.respond_to?(:decode_codepoint)

        document = @c.document
        name ||= document.config["font.default"]
        document.fonts.add(name, variant: (opts || {})[:variant] || :none)
      rescue StandardError
        nil
      end

      # Mirrors HexaPDF: decode, let `font.on_invalid_glyph` (and so any
      # configured `font.fallback`) supply a missing glyph, then encode. Tabs,
      # line breaks and the like are layout controls, never drawn.
      def drawable?(wrapper, char)
        key = [wrapper, char]
        return @drawable[key] if @drawable.key?(key)

        @drawable[key] = encodable?(wrapper, char)
      end

      def encodable?(wrapper, char)
        glyphs = [wrapper.decode_codepoint(char.ord)]
        if glyphs.first.is_a?(::HexaPDF::Font::InvalidGlyph)
          return true if glyphs.first.control_char?

          glyphs = @c.document.config["font.on_invalid_glyph"].call(char.ord, glyphs.first)
        end
        glyphs.all? { |g| !g.is_a?(::HexaPDF::Font::InvalidGlyph) && g.font_wrapper.encode(g) }
      rescue ::HexaPDF::Error
        false
      end

      def warn_missing_glyph(wrapper, char)
        return if @warned[[wrapper, char]]

        @warned[[wrapper, char]] = true
        name = wrapper.wrapped_font.full_name rescue wrapper.to_s
        warn format("carve-hexapdf: font '%s' has no glyph for U+%04X %p; drawing %p instead",
                    name, char.ord, char, REPLACEMENT)
      end

      # Link/highlight styles are decoration overlays on a run that may already
      # carry a variant or code font; the font they inherit from +base+ must not
      # clobber it (only a font set explicitly on the key itself wins), and a
      # block-level :box pseudo-property must never reach a run.
      def run_style(key)
        style = @styles.resolve(key).except(:box)
        return style if @styles.user_set?(key, :font)

        style.except(:font)
      end

      # Footnote definitions, keyed by label.
      #
      # They used to arrive as a `footnote_defs` MAP ON THE ROOT. PART 12 fixes
      # the root at `type`, `children` and `srcByteLength`, so carve-rb moved
      # them into the tree as `footnote` BLOCK nodes carrying a `label`
      # (carve-rb#19, #21). Reading the old root field found nothing, every
      # reference failed to resolve, and the endnote numbers silently vanished
      # from the PDF - the bodies still rendered, so the page looked plausible.
      #
      # They are collected from anywhere in the tree, not just the top level: a
      # definition written inside a container is still a definition.
      def collect_footnote_defs(doc)
        # The old root map first, so an AST stored by an earlier version still
        # renders - `render_ast` takes whatever the caller kept.
        defs = (doc[:footnote_defs] || {}).transform_keys(&:to_s)
        walk_footnote_defs(doc, defs)
        defs
      end

      def walk_footnote_defs(node, defs)
        return unless node.is_a?(Hash)

        if node[:type] == "footnote" && node[:key]
          defs[node[:key].to_s] ||= Array(node[:children])
        end

        node.each_value do |value|
          case value
          when Array then value.each { |child| walk_footnote_defs(child, defs) }
          when Hash  then walk_footnote_defs(value, defs)
          end
        end
      end

      # The directive that prints the notes, or nil when they go to the end. As in
      # the engine it is the first one outside any container, and it prints the
      # notes of the whole document, so all of them are numbered beforehand.
      def place_footnotes(doc)
        directive = footnotes_directive(doc[:children])
        return unless directive

        number_footnotes(doc[:children])
        # Grows while it is walked: a note can hold references to further notes.
        @footnotes.each { |fn| number_footnotes(fn[:inline] || fn[:blocks]) }
        directive if @footnotes.any?
      end

      def footnotes_directive(nodes)
        Array(nodes).each do |node|
          return node if node[:type] == "directive" && node[:kind] == "footnotes"

          found = footnotes_directive(node[:children]) if %w[section include].include?(node[:type])
          return found if found
        end
        nil
      end

      # Numbers the references below +nodes+ in the order they are drawn.
      def number_footnotes(nodes)
        stack = Array(nodes).reverse
        until stack.empty?
          item = stack.pop
          if note_reference?(item)
            number = register_footnote(item)
            @inline_note_numbers[item] = number if item[:type] == "inline_footnote"
          elsif !%w[footnote xref].include?(item[:type]) && !Anchors::UNDRAWN.include?(item[:type]) && !PLAIN_INLINES.include?(item[:type])
            stack.concat(plain_parts(item).reverse)
          end
        end
      end

      def note_bodies
        @footnotes.map { |fn| { children: fn[:inline] || fn[:blocks] } }
      end

      # Register a footnote occurrence and return its sequential number, or nil
      # when there is nothing to number (unresolvable reference). Repeated
      # references to the same definition share one number and one endnote.
      def register_footnote(node)
        if node[:type] == "inline_footnote"
          return @inline_note_numbers[node] if @inline_note_numbers.key?(node)

          @footnotes << { number: @footnotes.size + 1, inline: Array(node[:children]) }
          return @footnotes.last[:number]
        end

        id = node[:key]&.to_s
        if id && @footnote_defs.key?(id)
          return @footnote_numbers[id] ||= begin
            @footnotes << { number: @footnotes.size + 1, blocks: @footnote_defs[id] }
            @footnotes.last[:number]
          end
        end

        node[:number]
      end

      # Emit collected footnotes as a numbered endnote section under a short
      # separator rule, mirroring how the HTML renderer relocates footnotes. What
      # opens the notes of a directive stays on the page the first note starts on.
      def render_footnotes(target, directive = nil)
        return if @footnotes.empty?

        directive ? open_notes(directive, @footnotes.first, target) : footnotes_opener({}, target)
        # Grows while it is walked: a note can hold references to further notes.
        @footnotes.each_with_index { |fn, index| render_footnote(fn, target) unless directive && index.zero? }
      end

      # Draws the opener of a directive and its first note, which starts below it.
      def open_notes(directive, note, target)
        first = Array(note[:blocks]).first
        if first && page_break?(first)
          footnotes_opener(directive, target)
          return render_footnote(note, target)
        end

        # A container drops the margins at its edges.
        margin = [opener_text?(directive) ? 0 : 14, 0, 0]
        opener = keep_together(collect_boxes { |cont| footnotes_opener(directive, cont) }, style: { margin: margin })
        rest = []
        boxes = collect_boxes { |cont| rest = start_footnote(note, cont) }
        @c.new_page unless room_for?(opener, boxes.first)
        [opener, *boxes].each { |box| emit_box(box, target) }
        rest.each { |blk| block(blk, target) }
      end

      def collect_boxes(&) = ::HexaPDF::Document::Layout::ChildrenCollector.collect(@layout, &)

      # Whether the box and the start of the next one fit below what the page
      # holds. An empty page is all there is.
      def room_for?(box, following)
        return true if @c.page_empty?

        frame = @c.frame.dup
        until (fitted = frame.fit(box)).success?
          return false unless frame.find_next_region
        end
        frame.remove_area(fitted.mask)
        while frame.fit(following).failure?
          return false unless frame.find_next_region
        end
        true
      end

      def footnotes_opener(node, target)
        opener_text(node[:title], node[:groupLabel], target, margin: [0, 0, 2])
        target.box(:base, height: 1,
                   style: { margin: [14, 380, 6, 0], background_color: "bbbbbb", **anchor_style })
      end

      def render_footnote(note, target)
        start_footnote(note, target).each { |blk| block(blk, target) }
      end

      # Draws the number and the first block of a note and returns the blocks after it.
      def start_footnote(note, target)
        style = footnote_style(note)
        first, *rest = note[:blocks]
        runs = [{ text: "#{note[:number]}. " }]
        if note[:inline]
          target.formatted_text(runs + inline_runs(note[:inline], font_family: style[:font]), **style)
        elsif first && first[:type] == "paragraph"
          runs += @anchors.within(first) { inline_runs(first[:children], font_family: style[:font]) }
          target.formatted_text(runs, **style)
        else
          gap = { margin: [0, 0, BLOCK_GAP] } if @notes_directive && rest.empty? && note.equal?(@footnotes.last)
          with_first_block([first].compact, target, style: gap) { |cont| cont.formatted_text(runs, **style) }
        end
        rest
      end

      def footnote_style(note)
        style = style_for("footnote")
        style[:margin] = margin_before_text(style[:margin]) if @notes_directive && note.equal?(@footnotes.last)
        style
      end

      # Notes at a directive have text below them.
      def margin_before_text(margin)
        quad = ::HexaPDF::Layout::Style::Quad.new(margin || 0)
        [quad.top, quad.right, [quad.bottom, BLOCK_GAP].max, quad.left]
      end

      def base_font
        @styles.resolve("base")[:font]
      end

      def code_font
        @styles.resolve("code.inline")[:font]
      end

      def inline_math(node, ctx, out)
        if (img = call_renderer(:math, node[:value].to_s, !!node[:display]))
          spec = { box: [:image, img[:image]],
                   height: img[:height] || 11, valign: :baseline }
          spec[:width] = img[:width] if img[:width]
          out << spec.merge(inline_box_style(ctx))
        else
          out << run(node[:value].to_s, ctx.merge(code: true))
        end
      end

      def inline_image(node, ctx, out)
        return out << run("![#{node[:alt]}]#{SourceText.reference_suffix(node)}", ctx) if unresolved_reference?(node)

        image = load_image(@images.resolve(node[:src].to_s), node[:src])
        if image
          out << { box: [:image, image], height: 12, valign: :baseline, **inline_box_style(ctx) }
        else
          alt = node[:alt].to_s
          out << run(alt.empty? ? "[image]" : alt, ctx.merge(italic: true))
        end
      end

      # Invoke a renderer callable; returns {image:, width:, height:}, or nil when
      # there is no callable or its result is not an image HexaPDF can read.
      # Callables may return raw image bytes (String) or a Hash with :bytes
      # plus optional :width / :height (in points) controlling the drawn size,
      # so high-DPI rasters can embed at their intended dimensions.
      def call_renderer(key, *args)
        callable = @renderers[key] || @renderers[key.to_s]
        return nil unless callable

        result = callable.call(*args)
        result = { bytes: result } if result.is_a?(String)
        return nil unless result.is_a?(Hash) && result[:bytes].is_a?(String)

        image = load_image(StringIO.new(result[:bytes]), "#{key} renderer result")
        size = result.slice(:width, :height).select { |_, value| value.is_a?(Numeric) && value.positive? }
        image && { image: image, **size }
      rescue StandardError
        nil
      end

      def inline_children?(children)
        Array(children).any? { |c| INLINE_TYPES.include?(c[:type]) }
      end

      INLINE_TYPES = %w[
        text emphasis strong underline strike superscript subscript highlight
        small_caps code link image span math literal_inline raw_inline symbol emoji
        autolink xref caption_number mention tag citation_group inline_extension
        abbreviation footnote_ref inline_footnote soft_break hard_break
        non_breaking_space smart_punctuation ruby insert delete critic_comment
      ].freeze
    end
  end
end
