# frozen_string_literal: true

module EmailTemplates
  # Read structure from the editable template only. A value (such as a name or a
  # reason for rejection) cannot create headings, list items, links or markup.
  class MessageBody
    HEADING = /^(\#{1,2})[ \t]+/
    ITEM = /^(-|\*|\d+\.)[ \t]+/
    LISTS = %w[stale_reviews_text_list transactions_text_list constituent_disabilities_text_list].freeze
    INSTRUCTIONS = %w[footer_text default_options_text provider_info_instructions w9_resubmission_instructions
                      certification_submission_instructions certification_resubmission_instructions].freeze

    # Liquid and printed letters consume the plain string. Only the HTML
    # composer needs the original fragment and its own placeholder values.
    class Fragment < String
      def initialize(template, variables)
        @template = template
        @variables = variables
        super(template.render(**variables).last)
      end

      def html
        MessageBody.new(@template, @variables).html
      end
    end

    def initialize(template, variables)
      @variables = variables
      @renderer = Renderer.new(template: template, variables: variables)
      @helpers = ApplicationController.helpers
      @links = InlineLinks.new(template.locale)
      @pattern = @renderer.output_pattern
    end

    def html
      @numbered_items = 0
      blocks = @renderer.layout_source.split(/\r?\n[ \t]*\r?\n+/).flat_map { |block| render_block(block) }
      # A lone numbered line can be ordinary prose. Headings, bullets,
      # multiple steps and descriptive links benefit from HTML semantics.
      @helpers.safe_join(blocks.compact_blank, "\n") if @structured || @numbered_items > 1 || @links.linked
    end

    private

    def render_block(block)
      lines = block.lines(chomp: true)
      result = []
      until lines.empty?
        line = lines.first
        if (heading = HEADING.match(line))
          @structured = true
          result << @helpers.content_tag(heading[1].size == 1 ? :h1 : :h2, inline(heading.post_match))
          lines.shift
        elsif ITEM.match?(line)
          result << list(lines)
        elsif (name = block_variable(line))
          result << special_block(name, lines.shift)
        else
          group = [lines.shift]
          group << lines.shift while lines.any? && !ITEM.match?(lines.first) && !HEADING.match?(lines.first) && !block_variable(lines.first)
          result << paragraph(group)
        end
      end
      result
    end

    def block_variable(line)
      match = @pattern.match(line.strip)
      return unless match && match[0] == line.strip

      key = @renderer.output_name(match)
      key if %w[header_text footer_text].include?(key) || LISTS.include?(key)
    end

    def special_block(name, line)
      if name == 'footer_text'
        footer = @variables.fetch(name) { @variables[name.to_sym] }
        html = footer.html if footer.is_a?(Fragment)
        return paragraph([line]) unless html

        @structured = true
        return html
      end

      rows = @renderer.render_text(line).lines(chomp: true).compact_blank
      return if rows.empty?

      @structured = true
      if name == 'header_text'
        title = @helpers.tag.h1(rows.shift)
        return @helpers.safe_join([title] + rows.map { |row| @helpers.tag.p(row) })
      end

      @helpers.tag.ul(@helpers.safe_join(rows.map { |row| @helpers.tag.li(row.delete_prefix('- ')) }))
    end

    def list(lines, indent = '')
      ordered = lines.first.delete_prefix(indent).match?(/\A\d+\./)
      start = lines.first.to_i if ordered
      items = []
      expected = start
      while (match = list_marker(lines.first, indent)) && match[1].end_with?('.') == ordered
        lines.shift
        number = match[1].to_i if ordered
        item = list_item(match.post_match, lines, indent)
        items << @helpers.tag.li(item, value: number == expected ? nil : number)
        expected = number + 1 if ordered
      end

      content = @helpers.safe_join(items)
      if ordered
        @numbered_items += items.size
        @helpers.tag.ol(content, start: start == 1 ? nil : start)
      else
        @structured = true
        @helpers.tag.ul(content)
      end
    end

    def list_marker(line, indent)
      ITEM.match(line.delete_prefix(indent)) if line&.start_with?(indent)
    end

    # All levels consume the same lines. Leave siblings for the enclosing list.
    def list_item(text, lines, indent)
      item = [inline(text)]
      while (nested = lines.first&.[](/\A[ \t]+/)) && nested.length > indent.length
        if list_marker(lines.first, nested)
          item << list(lines, nested)
        else
          item << ' ' << inline(lines.shift.strip)
        end
      end
      @helpers.safe_join(item)
    end

    def paragraph(lines)
      # Omit a redundant plain-text label only when the link itself says exactly the same thing.
      if lines.size == 2 && (match = @pattern.match(lines.last)) && match[0] == lines.last
        key = @renderer.output_name(match)
        lines.shift if InlineLinks::URL_KEYS.include?(key.to_sym) && lines.first == "#{@links.label(link_key(key))}:"
      end
      parts = lines.map { |line| inline(line) }.compact_blank
      return if parts.empty?

      @helpers.tag.p(@helpers.safe_join(parts, @helpers.tag.br))
    end

    def inline(source)
      return @links.anchor(:w9_form, source) if source == InlineLinks::W9_FORM

      parts = []
      cursor = 0
      source.scan(@pattern) do
        match = Regexp.last_match
        next if match.begin(0) < cursor

        parts << source[cursor...match.begin(0)]
        key = @renderer.output_name(match)
        value = @renderer.render_text(match[0])
        cursor = match.end(0)
        if InlineLinks::URL_KEYS.include?(key.to_sym) && value.present?
          if InlineLinks::DASHBOARDS.include?(key) && (suffix = InlineLinks.dashboard_suffix(source[cursor..], @pattern))
            cursor += suffix.size
            value += @renderer.render_text(suffix)
          end
          parts << @links.anchor(link_key(key), value)
        elsif INSTRUCTIONS.include?(key)
          destinations = InlineLinks.destinations(@variables)
          parts << @helpers.safe_join(value.lines(chomp: true).map { |row| @links.render(row, destinations) }, @helpers.tag.br)
        else
          parts << @helpers.safe_join(String.new(value).lines(chomp: true), @helpers.tag.br)
        end
      end
      parts << source[cursor..]
      @helpers.safe_join(parts)
    end

    def link_key(key)
      return :program_website_url if key == 'website_url'
      return key unless key == 'secure_upload_url'

      InlineLinks.upload_key(@variables.symbolize_keys)
    end
  end
end
