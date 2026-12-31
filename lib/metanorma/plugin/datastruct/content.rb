# frozen_string_literal: true

require "json"
require "yaml"
require_relative "path_resolver"

module Metanorma
  module Plugin
    module Datastruct
      # Loading data sources for the structured-text directives: YAML and
      # JSON files resolved against the document, and YAML/JSON source
      # blocks extracted from anchors in the document.
      module Content
        include PathResolver

        protected

        def yaml_content_from_file(resolved_file_path)
          unless File.exist?(resolved_file_path)
            log_content_error(
              "YAML file referenced in [yaml2text] block not found: " \
              "#{resolved_file_path}",
            )
            return
          end

          YAML.safe_load(
            File.read(resolved_file_path, encoding: "UTF-8"),
            permitted_classes: [Date, Time, Symbol],
            permitted_symbols: [],
            aliases: true,
          )
        end

        def yaml_content_from_anchor(document, anchor)
          YAML.safe_load(
            document.attributes["source_blocks"][anchor],
            permitted_classes: [Date, Time, Symbol],
            permitted_symbols: [],
            aliases: true,
          )
        end

        def json_content_from_file(resolved_file_path)
          JSON.parse(File.read(resolved_file_path, encoding: "UTF-8"))
        end

        def json_content_from_anchor(document, anchor)
          JSON.parse(document.attributes["source_blocks"][anchor])
        end

        def content_from_file(document, file_path)
          resolved_file_path = relative_file_path(document, file_path)
          load_content_from_file(resolved_file_path)
        end

        def load_file_content(document, file_path)
          resolved_file_path = relative_file_path(document, file_path)
          load_content_from_file(resolved_file_path)
        end

        def content_from_anchor(document, anchor)
          source_blocks = document.attributes["source_blocks"] || {}
          source_block = source_blocks[anchor]
          raise KeyError, "No source block found for anchor ##{anchor}" if
            source_block.nil?

          if json_content?(source_block)
            json_content_from_anchor(document, anchor)
          else
            yaml_content_from_anchor(document, anchor)
          end
        end

        def load_content_from_file(resolved_file_path)
          unless File.exist?(resolved_file_path)
            log_content_error(
              "Failed to load content from file: #{resolved_file_path}",
            )
          end

          if json_file?(resolved_file_path)
            json_content_from_file(resolved_file_path)
          else
            yaml_content_from_file(resolved_file_path)
          end
        end

        def json_or_yaml_filepath?(file_path)
          file_path.end_with?(".json", ".yaml", ".yml")
        end

        def json_file?(file_path)
          file_path.end_with?(".json")
        end

        def json_content?(content)
          content.start_with?("{", "[")
        end

        private

        def log_content_error(message)
          if defined?(::Metanorma::Util) && ::Metanorma::Util.respond_to?(:log)
            ::Metanorma::Util.log(message, :error)
          else
            Kernel.warn(message)
          end
        end
      end
    end
  end
end
