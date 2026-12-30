# frozen_string_literal: true

require "asciidoctor"
require "asciidoctor/reader"
require_relative "liquid_environment"
require_relative "source_extractor"
require_relative "structured_text"

module Metanorma
  module Plugin
    module Datastruct
      # Legacy Asciidoctor adapter for the structured-text engine: reads
      # the reader's lines, extracts anchored source blocks, expands this
      # preprocessor's directive blocks and hands the lines on to
      # Asciidoctor. The model front end runs {StructuredText} directly
      # through the Ceradoc before_parse hook ({ModelHook}).
      class BaseStructuredTextPreprocessor <
        Asciidoctor::Extensions::Preprocessor

        def initialize(config = {})
          super
          liquid_environment
        end

        def process(document, reader)
          input_lines = reader.readlines
          SourceExtractor.extract(document, input_lines)
          engine = StructuredText.new(
            block_name: config[:block_name],
            document: document,
          )
          Asciidoctor::Reader.new(engine.process(input_lines))
        end

        private

        # The plugin's Liquid environment is per Ractor: metanorma compiles
        # documents in non-main Ractors, where Liquid's process-global
        # registration surfaces are closed. LiquidEnvironment owns the tags,
        # the filters and the reason the filter set is built at load time
        # (metanorma-plugin-datastruct#96, #98).
        def liquid_environment
          LiquidEnvironment.current
        end
      end
    end
  end
end
