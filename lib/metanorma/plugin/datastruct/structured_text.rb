# frozen_string_literal: true

require "set"
require "liquid"
require_relative "content"
require_relative "liquid_environment"
require_relative "path_resolver"
require_relative "source_extractor"

module Metanorma
  module Plugin
    module Datastruct
      # The structured-text directive engine: expands `[yaml2text,...]`,
      # `[json2text,...]` and `[data2text,...]` blocks in AsciiDoc source
      # lines into rendered AsciiDoc text.
      #
      # Pure line-oriented processing: it reads the document through the
      # small interface Asciidoctor's document object and the model front
      # end's {Model::Document} both provide (attributes, path_resolver,
      # logger), so the legacy Asciidoctor extension and the Ceradoc
      # before_parse hook run the same engine.
      class StructuredText
        include Content
        include PathResolver

        LOAD_FILE_FILTER_REGEXP = /\|\s*load_file\s*(?=[}%])/.freeze
        NESTED_CONTEXT_SUFFIX = {
          "yaml2text" => "yaml",
          "json2text" => "json",
          "data2text" => "yaml",
        }.freeze
        INCLUDE_PATH_OPTION = "include_path"
        TEMPLATE_OPTION = "template"

        def initialize(block_name:, document:)
          @block_name = block_name
          @document = document
        end

        # +lines+: source lines without line endings (the form
        # Asciidoctor::Reader#readlines yields). Returns the expanded lines,
        # also without line endings.
        def process(lines)
          input_lines = lines.to_enum
          result = []
          loop do
            result.push(*process_text_blocks(input_lines))
          end
          result
        end

        private

        attr_reader :document

        def process_text_blocks(input_lines)
          line = input_lines.next
          block_match = match_block(line)
          return [line] if block_match.nil?

          end_mark = input_lines.next
          parse_template(
            collect_internal_block_lines(input_lines, end_mark),
            block_match,
          )
        end

        def match_block(line)
          line.match(two_argument_block_regexp) ||
            line.match(one_argument_block_regexp)
        end

        def two_argument_block_regexp
          @two_argument_block_regexp ||= /^\[#{@block_name},(.+?),(.+?)\]/
        end

        def one_argument_block_regexp
          @one_argument_block_regexp ||= /^\[#{@block_name},(.+?)\]/
        end

        def collect_internal_block_lines(input_lines, end_mark)
          current_block = []
          nested_marks = Set.new
          while (block_line = input_lines.next) != end_mark
            if (nested_match = block_line.match(two_argument_block_regexp))
              current_block
                .push(*nested_context_tag(nested_match[1],
                                          nested_match[2]).split("\n"))
              next nested_marks.add(input_lines.next)
            end

            if nested_marks.include?(block_line)
              current_block.push(
                "{% endwith_#{nested_context_suffix}_nested_context %}",
              )
              next nested_marks.delete(block_line)
            end
            current_block.push(rewrite_load_file(block_line))
          end
          current_block
        end

        def nested_context_suffix
          NESTED_CONTEXT_SUFFIX[@block_name]
        end

        def nested_context_tag(file_path, context_name)
          absolute_file_path = relative_file_path(document, file_path)
          <<~TEMPLATE
            {% capture nested_file_path %}
            #{absolute_file_path}
            {% endcapture %}
            {% with_#{nested_context_suffix}_nested_context nested_file_path, #{context_name}  %}
          TEMPLATE
        end

        # `| load_file` resolves relative to the document directory, like
        # the other file references in a block.
        def rewrite_load_file(line)
          return line unless line.include?("load_file")

          line.gsub(LOAD_FILE_FILTER_REGEXP,
                    "| loadfile: \"#{document.attributes['docdir']}\"")
        end

        def parse_template(current_block, block_match)
          transformed_liquid_lines = current_block.map do |line|
            transform_line_liquid(line)
          end
          contexts, include_path, template_path = resolve_context(block_match)
          parse_context_block(
            context_lines: transformed_liquid_lines,
            contexts: contexts,
            include_path: include_path,
            template_path: template_path,
          )
        rescue StandardError => e
          document.logger.warn(
            "Failed to parse #{@block_name} block: #{e.message}",
          )
          []
        end

        def resolve_context(block_match)
          return content_from_multiple_contexts(block_match) if
            block_match[1].include?("=")

          context_name = block_match[2].strip
          [
            { context_name => content_from_source(block_match[1].strip) },
            nil,
            nil,
          ]
        end

        # Contexts after the first comma, each `name=path` (or
        # `name=#anchor`), plus the optional `include_path=` and
        # `template=` options. The block name's regex captures the groups
        # around the first comma; later entries stay folded into the last
        # group, so every group is split on commas again.
        def content_from_multiple_contexts(block_match)
          contexts = {}
          include_path = nil
          template_path = nil
          (1..block_match.size - 1).each do |index|
            group = block_match[index]
            next if group.nil?

            group.split(",").each do |entry|
              context_name, path = entry.strip.split("=", 2)
              next if path.nil?

              case context_name.strip
              when INCLUDE_PATH_OPTION
                include_path = path.strip
              when TEMPLATE_OPTION
                template_path = path.strip
              else
                contexts[context_name.strip] = content_from_source(path.strip)
              end
            end
          end
          [contexts, include_path, template_path]
        end

        def content_from_source(path)
          if path.start_with?("#")
            content_from_anchor(document, path[1..])
          else
            content_from_file(document, path)
          end
        end

        # The block name decides what a file path loads: json2text loads
        # JSON only, yaml2text YAML only, and data2text picks the format
        # from the file extension.
        def content_from_file(document, file_path)
          resolved = relative_file_path(document, file_path)
          case @block_name
          when "json2text"
            json_content_from_file(resolved)
          when "yaml2text"
            yaml_content_from_file(resolved)
          else
            load_file_content(document, file_path)
          end
        end

        def transform_line_liquid(line)
          transformed = replace_block_starts(line)
          transformed = replace_block_end(transformed)
          transformed = double_single_braces(transformed)
          transformed = replace_index_shorthand(transformed)
          transformed = apply_operator(transformed, "+", "plus")
          transformed = apply_operator(transformed, "-", "minus")
          apply_values_transform(transformed)
        end

        # `{data.items.*,item,EOF}` -> `{% keyiterator data.items, item %}`
        def replace_block_starts(line)
          out = +""
          index = 0
          while index < line.length
            replacement = block_start_replacement(line, index)
            if replacement
              out << replacement[0]
              index = replacement[1]
            else
              out << line[index]
              index += 1
            end
          end
          out
        end

        def block_start_replacement(line, open)
          return nil unless line[open] == "{"

          close = line.index("}", open + 1)
          return nil unless close

          tag = block_start_tag(line[(open + 1)...close])
          tag && [tag, close + 1]
        end

        def block_start_tag(inner)
          marker = inner.index(".*,")
          return nil unless marker && marker.positive?

          rest = inner[(marker + 3)..].to_s
          comma = rest.index(",")
          return nil unless comma && comma.positive? && comma < rest.length - 1

          "{% keyiterator #{inner[0...marker]}, #{rest[0...comma]} %}"
        end

        # A line holding only an upper-case block end marker: `{END}`.
        def replace_block_end(line)
          return line unless upper_brace_marker?(line)

          "{% endkeyiterator %}"
        end

        def upper_brace_marker?(line)
          return false unless line.start_with?("{") && line.end_with?("}")

          inner = line[1...-1]
          !inner.empty? &&
            inner.each_char.all? { |char| char >= "A" && char <= "Z" }
        end

        # `{name}` -> `{{name}}`, leaving `{{...}}` and `{%...%}` alone.
        def double_single_braces(line)
          out = +""
          index = 0
          while index < line.length
            close = single_brace_close(line, index)
            if close
              out << "{{" << line[(index + 1)...close] << "}}"
              index = close + 1
            else
              out << line[index]
              index += 1
            end
          end
          out
        end

        def single_brace_close(line, open)
          return nil unless line[open] == "{"
          return nil if open.positive? && line[open - 1] == "{"
          return nil if line[open + 1] == "%"

          close = open + 1
          while close < line.length
            char = line[close]
            return nil if char == "{"
            if char == "}"
              return nil if close == open + 1
              return nil if line[close - 1] == "%"
              return nil if line[close + 1] == "}"

              return close
            end
            close += 1
          end
          nil
        end

        # `data.items#` -> `index`
        def replace_index_shorthand(line)
          out = +""
          index = 0
          while index < line.length
            unless shorthand_char?(line[index])
              out << line[index]
              index += 1
              next
            end

            finish = index
            finish += 1 while finish < line.length &&
              shorthand_char?(line[finish])
            if finish < line.length && line[finish] == "#"
              out << "index"
              index = finish + 1
            else
              out << line[index...finish]
              index = finish
            end
          end
          out
        end

        def shorthand_char?(char)
          (char >= "a" && char <= "z") || char == "."
        end

        def apply_operator(line, operator, filter)
          transform_double_braces(line) do |inner|
            converted = operator_expression(inner, operator, filter)
            converted ? " #{converted} " : inner
          end
        end

        def operator_expression(inner, operator, filter)
          trimmed = inner.rstrip
          digits_start = trailing_digits_start(trimmed)
          return nil unless digits_start

          prefix = trimmed[0...digits_start]
          return nil if prefix.empty? || prefix[-1].strip != ""

          head = prefix.rstrip
          return nil unless head.end_with?(operator)

          before_operator = head[0...-1]
          return nil if before_operator.empty? || before_operator[-1].strip != ""

          expression = before_operator[0...-1]
          return nil if expression.empty?

          "#{expression} | #{filter}: #{trimmed[digits_start..]}"
        end

        def trailing_digits_start(text)
          start = text.length
          start -= 1 while start.positive? && digit?(text[start - 1])
          start == text.length ? nil : start
        end

        def digit?(char)
          char >= "0" && char <= "9"
        end

        def transform_double_braces(line)
          out = +""
          index = 0
          while index < line.length
            if line[index, 2] == "{{"
              close = line.index("}}", index + 2)
              if close
                out << "{{" << yield(line[(index + 2)...close]) << "}}"
                index = close + 2
                next
              end
            end
            out << line[index]
            index += 1
          end
          out
        end

        # `{{data.items.values[1]}}` ->
        # `{% assign custom_value = data.items | values %}{{custom_value[1]}}`
        def apply_values_transform(line)
          out = +""
          index = 0
          while index < line.length
            converted = values_replacement(line, index)
            if converted
              out << converted[0]
              index = converted[1]
            else
              out << line[index]
              index += 1
            end
          end
          out
        end

        def values_replacement(line, open)
          return nil unless line[open, 2] == "{{"

          close = line.index("}}", open + 2)
          return nil unless close

          tag = values_tag(line[(open + 2)...close])
          tag && [tag, close + 2]
        end

        def values_tag(inner)
          marker = inner.rindex(".values")
          return nil unless marker && marker.positive?

          "{% assign custom_value = #{inner[0...marker]} | values %}" \
            "{{custom_value#{inner[(marker + 7)..]}}}"
        end

        def parse_context_block(context_lines:, contexts:,
                                include_path: nil, template_path: nil)
          template_string = if template_path
                              File.read(
                                relative_file_path(document, template_path),
                                encoding: "UTF-8",
                              )
                            else
                              context_lines.join("\n")
                            end
          file_system_root = if include_path
                               relative_file_path(document, include_path)
                             else
                               relative_file_path(document, "")
                             end
          render_result, errors = render_liquid_string(
            template_string: template_string,
            contexts: contexts,
            file_system_root: file_system_root,
          )
          notify_render_errors(errors)
          render_result.split("\n")
        end

        def render_liquid_string(template_string:, contexts:,
                                 file_system_root:)
          liquid_template = ::Liquid::Template.parse(
            template_string, environment: LiquidEnvironment.current,
          )
          liquid_template.registers[:file_system] =
            ::Liquid::LocalFileSystem.new(file_system_root)
          rendered_string = liquid_template.render(
            contexts,
            strict_variables: true,
            error_mode: :warn,
          )
          [rendered_string, liquid_template.errors]
        end

        def notify_render_errors(errors)
          errors.each do |error_obj|
            document.logger.warn("Liquid render error: #{error_obj.message}")
          end
        end
      end
    end
  end
end
