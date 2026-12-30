# frozen_string_literal: true

require_relative "../source_extractor"
require_relative "../structured_text"

module Metanorma
  module Plugin
    module Datastruct
      module Model
        # Source-text preprocessing for the model front end: the plugin's
        # structured-text directives expanded before Ceradoc parses the
        # AsciiDoc source. The three block names run in their legacy
        # registration order; each pass is a no-op on text without its
        # directive.
        class Source
          BLOCK_NAMES = %w[json2text yaml2text data2text].freeze

          def initialize(document)
            @document = document
          end

          def process(text)
            lines = source_lines(text)
            SourceExtractor.extract(@document, lines)
            expanded = BLOCK_NAMES.reduce(lines) do |current, block_name|
              StructuredText.new(
                block_name: block_name, document: @document
              ).process(current)
            end
            expanded.join("\n")
          end

          private

          # Split preserving the source's newlines: joining the lines with
          # "\n" reproduces the original text. A trailing "\r" (CRLF input)
          # is dropped, as line-based processing expects.
          def source_lines(text)
            text.split("\n", -1).map { |line| line.delete_suffix("\r") }
          end
        end
      end
    end
  end
end
