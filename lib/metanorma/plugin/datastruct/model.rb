# frozen_string_literal: true

module Metanorma
  module Plugin
    module Datastruct
      # Model-front-end document context and source preprocessing.
      module Model
        autoload :Document, "metanorma/plugin/datastruct/model/document"
        autoload :Source, "metanorma/plugin/datastruct/model/source"
      end
    end
  end
end
