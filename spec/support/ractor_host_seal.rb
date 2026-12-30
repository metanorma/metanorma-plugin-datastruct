# frozen_string_literal: true

require "set"
require "asciidoctor"
require "liquid"

# Host-side Ractor seal for the datastruct conformance spec.
#
# metanorma compiles documents in non-main Ractors: before the workers spawn,
# the host seals Asciidoctor's and Liquid's process-global registries
# (Metanorma::Compile::RactorSeal, metanorma/metanorma#1887). The seal is not
# in a released metanorma yet (3.6.14), so the child Ruby processes of
# spec/ractor_conformance_spec.rb install this minimal equivalent for the
# globals the datastruct plugin API reads, then spawn the worker Ractor.
#
# Everything here runs in the child process's main Ractor.
module RactorHostSeal
  module_function

  def install!
    install_context!
    resolve_plugin_autoloads!
    seal_constants!(::Asciidoctor)
    seal_constants!(::Liquid)
    seal_safe_mode!
    seal_processor_configs!
    seal_converter_factory!
    seal_extension_groups!
    seal_liquid!
  end

  # The host resolves every plugin namespace's autoloads in main before
  # sealing processor configs (Metanorma::Compile::RactorSeal), so a
  # processor class named by an extension group is loaded here and its
  # config frozen. Mirror that for the plugin under test: its legacy
  # Asciidoctor adapters autoload and must be loaded before the seal.
  def resolve_plugin_autoloads!
    return unless defined?(::Metanorma::Plugin)

    queue = [::Metanorma::Plugin]
    seen = {}
    until queue.empty?
      mod = queue.shift
      next if seen[mod]

      seen[mod] = true
      mod.constants(false).each do |name|
        value = mod.const_get(name, false)
        if value.is_a?(Module) && value.name&.start_with?("Metanorma::Plugin::")
          queue << value
        end
      rescue NameError, LoadError
        nil
      end
    end
  end

  # Metanorma::Context (lib/metanorma/context.rb on metanorma's Ractor branch)
  # is the per-Ractor home for mutable state; the host's worker-side
  # Liquid::Environment.default is memoised in it. 3.6.14 does not ship the
  # class, so provide the same surface for the child process.
  def install_context!
    return if defined?(::Metanorma::Context)

    require File.expand_path("metanorma/ractor_context_stub", __dir__)
  end

  # A worker Ractor may only read shareable constants: deep-freeze the
  # unfrozen data constants in the namespace tree.
  def seal_constants!(root)
    queue = [root]
    seen = {}
    until queue.empty?
      mod = queue.shift
      next if seen[mod]

      seen[mod] = true
      mod.constants(false).each do |name|
        next if mod.autoload?(name)

        value = constant_value(mod, name) or next
        if value.is_a?(Module)
          queue << value if value.name&.start_with?("#{root.name}::")
        elsif !Ractor.shareable?(value)
          begin
            Ractor.make_shareable(value)
          rescue Ractor::Error
            # A tolerant walk: a worker reading an unserialisable constant
            # raises on its own.
            nil
          end
        end
      end
    end
  end

  def constant_value(mod, name)
    mod.const_get(name, false)
  rescue NameError, LoadError
    nil
  end

  def seal_safe_mode!
    names = {}
    ::Asciidoctor::SafeMode.constants(false).each do |const|
      names[::Asciidoctor::SafeMode.const_get(const, false)] =
        const.to_s.downcase
    end
    ::Asciidoctor::SafeMode.instance_variable_set(
      :@names_by_value, Ractor.make_shareable(names.freeze),
    )
  end

  def seal_processor_configs!
    queue = [::Asciidoctor::Extensions::Processor]
    until queue.empty?
      klass = queue.shift
      queue.concat(klass.subclasses)
      Ractor.make_shareable(klass.config)
    end
  end

  def seal_converter_factory!
    table = {}
    ::Asciidoctor::Converter::DefaultFactory::PROVIDED.each_key do |name|
      table[name] = ::Asciidoctor::Converter.for(name)
    end
    ::Asciidoctor::Converter.converters.each do |name, converter|
      table[name] = converter
    end
    ::Asciidoctor::BACKEND_ALIASES.each do |name, target|
      table[name] = table[target] if table.key?(target)
    end
    const_set(:CONVERTERS, Ractor.make_shareable(table.freeze))
    ::Asciidoctor::Converter.singleton_class.prepend(ConverterFactorySeal)
  end

  # Worker-side converter lookup: DefaultFactory keeps @@registry in class
  # variables, which a worker may not read.
  module ConverterFactorySeal
    def for(backend)
      return super if Ractor.current == Ractor.main

      RactorHostSeal::CONVERTERS.fetch(backend) do
        RactorHostSeal::CONVERTERS["html5"]
      end
    end
  end

  def seal_extension_groups!
    ::Asciidoctor::Extensions.groups
    Ractor.make_shareable(
      ::Asciidoctor::Extensions.instance_variable_get(:@groups),
    )
  end

  # Liquid::Environment and Liquid::StrainerTemplate build paths write class
  # ivars, which only the main Ractor may do: pre-build the worker strainer
  # template class here and give every worker its own Environment over that
  # class.
  #
  # The filter set mirrors the host seal exactly: Liquid::StandardFilters plus
  # the isodoc i18n filters, and nothing else. The host cannot know which
  # filters a plugin registers, so including a plugin's filters here would
  # make the conformance spec pass while the plugin still fails in a real
  # worker (metanorma-plugin-datastruct#98).
  def seal_liquid!
    klass = Class.new(::Liquid::StrainerTemplate)
    filters = [::Liquid::StandardFilters]
    filters << ::IsoDoc::I18n::Liquid if defined?(::IsoDoc::I18n::Liquid)
    filters.each { |filter| klass.include(filter) }
    method_names = filters.each_with_object(::Set.new) do |filter, acc|
      acc.merge(filter.public_instance_methods.map(&:to_s))
    end.freeze
    const_set(:LIQUID_FILTER_METHODS, method_names)
    filter_methods = Ractor.make_shareable(proc do
      RactorHostSeal::LIQUID_FILTER_METHODS
    end)
    klass.define_singleton_method(:filter_methods, &filter_methods)
    @liquid_strainer_class = klass
    ::Liquid::Environment.prepend(LiquidEnvironmentSeal)
    ::Liquid::Environment.singleton_class.prepend(LiquidEnvironmentSeal)
  end

  def liquid_strainer_class
    @liquid_strainer_class
  end

  # Worker-side Liquid::Environment.default and Environment.new, served from
  # Metanorma::Context exactly as the host seal serves them.
  module LiquidEnvironmentSeal
    def default
      return super if Ractor.current == Ractor.main

      ::Metanorma::Context.current.fetch(:metanorma_liquid_environment) do
        RactorHostSeal.build_liquid_environment
      end
    end

    def initialize
      return super if Ractor.current == Ractor.main

      @tags = ::Liquid::Tags::STANDARD_TAGS.dup
      @error_mode = :lax
      @strainer_template = RactorHostSeal.liquid_strainer_class
      @exception_renderer = ->(exception) { exception }
      @file_system = ::Liquid::BlankFileSystem.new
      @default_resource_limits = ::Liquid::Const::EMPTY_HASH
      @strainer_template_class_cache = {}
    end
  end

  def build_liquid_environment
    env = ::Liquid::Environment.allocate
    env.send(:initialize)
    env
  end
end
