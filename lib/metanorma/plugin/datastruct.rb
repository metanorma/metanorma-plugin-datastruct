# frozen_string_literal: true

module Metanorma
  module Plugin
    module Datastruct
      autoload :BaseStructuredTextPreprocessor,
               "metanorma/plugin/datastruct/base_structured_text_preprocessor"
      autoload :Content, "metanorma/plugin/datastruct/content"
      autoload :Data2TextPreprocessor,
               "metanorma/plugin/datastruct/data2_text_preprocessor"
      autoload :Json2TextPreprocessor,
               "metanorma/plugin/datastruct/json2_text_preprocessor"
      autoload :Model, "metanorma/plugin/datastruct/model"
      autoload :PathResolver, "metanorma/plugin/datastruct/path_resolver"
      autoload :SourceExtractor, "metanorma/plugin/datastruct/source_extractor"
      autoload :StructuredText, "metanorma/plugin/datastruct/structured_text"
      autoload :Yaml2TextPreprocessor,
               "metanorma/plugin/datastruct/yaml2_text_preprocessor"
    end
  end
end
