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
      # The plugin's Liquid environment, built once in the main Ractor and
      # published as shareable read-only content.
      #
      # Liquid::Environment.new can only run in the main Ractor: it
      # materializes a strainer class per environment, and
      # Liquid::StrainerTemplate.inherited sets an instance variable on that
      # class - Ruby forbids setting a class's instance variables from a
      # non-main Ractor, even for a class the worker itself just created
      # (Ractor::IsolationError). The environment a worker renders with
      # therefore cannot be built there: the main Ractor builds it,
      # Ractor.make_shareable seals it, and every Ractor reads {ENVIRONMENT}.
      #
      # Nothing on the plugin's render path mutates the sealed environment:
      # it registers no per-render filters, so Liquid's strainer-template
      # class cache (#create_strainer) is never written.
      class LiquidEnvironment
        # Liquid's identity exception renderer. Liquid's own is a lambda
        # defined inside Environment#initialize, whose +self+ is the
        # environment being sealed - a self-referential proc, which
        # make_shareable rejects. This one's self is this class, so sealing
        # the environment seals it.
        IDENTITY_RENDERER = ->(exception) { exception }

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

        # The invokable filter method names of {FILTERS}, computed here
        # because a worker can neither read the class ivar Liquid would build
        # nor add a filter to it.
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

        # The strainer template every environment renders through.
        # Complete before any worker spawns; {Liquid::Environment#register_filter}
        # must never be called on it.
        STRAINER_TEMPLATE = build_strainer_template

        # The environment every Ractor renders with: the plugin's custom tags
        # and filters, registered before the seal.
        ENVIRONMENT = Ractor.make_shareable(
          ::Liquid::Environment.new.tap do |environment|
            TAGS.each { |name, tag| environment.register_tag(name, tag) }
            environment.strainer_template = STRAINER_TEMPLATE
            environment.exception_renderer = IDENTITY_RENDERER
          end,
        )
        private_constant :IDENTITY_RENDERER

        class << self
          # The sealed Liquid environment, shared read-only with every Ractor.
          def current
            ENVIRONMENT
          end
        end
      end
    end
  end
end
