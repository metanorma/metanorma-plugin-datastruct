# frozen_string_literal: true

require_relative "base_structured_text_preprocessor"

module Metanorma
  module Plugin
    module Datastruct
      class Yaml2TextPreprocessor < BaseStructuredTextPreprocessor
        def initialize(config = {})
          super
          @config[:block_name] = "yaml2text"
        end
      end
    end
  end
end
