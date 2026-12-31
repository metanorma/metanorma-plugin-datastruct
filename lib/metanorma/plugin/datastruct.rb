# frozen_string_literal: true

module Metanorma
  module Plugin
    module Datastruct
      autoload :Content, "metanorma/plugin/datastruct/content"
      autoload :Model, "metanorma/plugin/datastruct/model"
      autoload :PathResolver, "metanorma/plugin/datastruct/path_resolver"
      autoload :SourceExtractor, "metanorma/plugin/datastruct/source_extractor"
      autoload :StructuredText, "metanorma/plugin/datastruct/structured_text"
    end
  end
end
