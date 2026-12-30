# frozen_string_literal: true

require "liquid"
require "liquid/custom_blocks/key_iterator"
require "liquid/custom_blocks/with_yaml_nested_context"
require "liquid/custom_blocks/with_json_nested_context"
require "liquid/custom_filters/values"
require "liquid/custom_filters/loadfile"
require "liquid/custom_filters/replace_regex"

module Metanorma
  module Plugin
    module Datastruct
      # The plugin's Liquid environment: one per Ractor.
      #
      # metanorma compiles documents in non-main Ractors, and in a worker both
      # of Liquid's registration surfaces are closed. The host hands a worker
      # an Environment whose strainer template is already sealed — its
      # {Liquid::StrainerTemplate#filter_methods} Set is frozen — so
      # {Liquid::Environment#register_filter} raises FrozenError there; and a
      # worker may not build a subclass of {Liquid::StrainerTemplate} either,
      # because its inherited hook writes a class ivar. So the filter set is
      # built once at load time, in the main Ractor, and every Ractor composes
      # its own environment over it.
      class LiquidEnvironment
        # Per-Ractor storage key of this plugin's environment.
        KEY = :metanorma_plugin_datastruct_liquid_environment

        # The tags the plugin's templates are written in.
        TAGS = {
          "keyiterator" => ::Liquid::CustomBlocks::KeyIterator,
          "with_yaml_nested_context" =>
            ::Liquid::CustomBlocks::WithYamlNestedContext,
          "with_json_nested_context" =>
            ::Liquid::CustomBlocks::WithJsonNestedContext,
        }.freeze

        # Everything the plugin's templates may call as a filter.
        FILTERS = [
          ::Liquid::StandardFilters,
          ::Liquid::CustomFilters,
        ].freeze

        # The invokable filter method names of {FILTERS}, computed here because
        # a worker can neither read the class ivar Liquid would build nor add
        # a filter to it.
        FILTER_METHOD_NAMES = FILTERS.each_with_object(::Set.new) do |f, acc|
          acc.merge(f.public_instance_methods.map(&:to_s))
        end.freeze

        # A worker Ractor can neither add a filter to the sealed strainer
        # template it is handed nor build a subclass of
        # Liquid::StrainerTemplate, so the class is built here, at load time
        # in the main Ractor, with the filter set complete. filter_methods is
        # pinned to a shareable frozen Set: the class ivar Liquid would build
        # on inheritance is not readable from a worker.
        def self.build_strainer_template
          klass = Class.new(::Liquid::StrainerTemplate)
          FILTERS.each { |filter| klass.include(filter) }
          names = Ractor.make_shareable(FILTER_METHOD_NAMES)
          filter_methods = Ractor.make_shareable(proc { names })
          klass.define_singleton_method(:filter_methods, &filter_methods)
          klass
        end
        private_class_method :build_strainer_template

        # The strainer template every Ractor's environment renders through.
        # Complete before any worker spawns; {Liquid::Environment#register_filter}
        # must never be called on it.
        STRAINER_TEMPLATE = build_strainer_template

        class << self
          # The environment of the current Ractor, built on first use.
          def current
            Ractor.current[KEY] ||= build
          end

          # Registers the plugin's tags and hands the environment the
          # load-time filter set. Registering a tag only writes this Ractor's
          # own environment, so it is safe where a worker runs.
          def build
            environment = ::Liquid::Environment.new
            TAGS.each { |name, tag| environment.register_tag(name, tag) }
            environment.strainer_template = STRAINER_TEMPLATE
            environment
          end
        end
      end
    end
  end
end
