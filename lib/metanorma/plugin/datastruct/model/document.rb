# frozen_string_literal: true

module Metanorma
  module Plugin
    module Datastruct
      module Model
        # The document context the structured-text engine reads inside the
        # Ceradoc model front end: the subset of the Asciidoctor document
        # API the engine relies on (document attributes, the path resolver,
        # and the logger).
        #
        # One instance is kept per source parse in the source context's
        # attributes, so anchors extracted from the document and its
        # includes accumulate in `attributes["source_blocks"]` across the
        # parse.
        class Document
          # The document logger surface the engine uses (warn). Routes to
          # the metanorma log when present.
          class Logger
            def warn(message)
              if defined?(::Metanorma::Util) &&
                  ::Metanorma::Util.respond_to?(:log)
                ::Metanorma::Util.log(message, :warning)
              else
                Kernel.warn(message)
              end
            end
          end

          attr_reader :attributes, :base_dir

          def initialize(base_dir:, docfile: nil)
            @base_dir = base_dir && File.expand_path(base_dir)
            @attributes = {}
            assign_docfile(docfile || default_docfile)
          end

          # The path resolver surface the plugin's PathResolver and
          # SourceExtractor call.
          def path_resolver
            self
          end

          # Resolve +file+ against +base+, with a relative base taken
          # against the document directory (as Asciidoctor's PathResolver
          # does).
          def system_path(file, base = nil)
            start = base.to_s.empty? ? @base_dir : base.to_s
            if @base_dir && !absolute_path?(start)
              start = File.expand_path(start, @base_dir)
            end
            File.expand_path(file.to_s, start.to_s.empty? ? "." : start)
          end

          def logger
            @logger ||= Logger.new
          end

          private

          def assign_docfile(path)
            return unless path

            expanded = absolute_path?(path.to_s) ? path.to_s : File.expand_path(
              path.to_s, @base_dir || "."
            )
            @attributes["docfile"] = expanded
            @attributes["docdir"] = File.dirname(expanded)
          end

          def default_docfile
            @base_dir && File.join(@base_dir, "document.adoc")
          end

          def absolute_path?(path)
            path.start_with?("/") || path.match?(/\A[A-Za-z]:[\\\/]/)
          end
        end
      end
    end
  end
end
