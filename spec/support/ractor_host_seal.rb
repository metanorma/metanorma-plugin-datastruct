# frozen_string_literal: true

require "set"
require "liquid"

# Host-side Ractor seal for the datastruct conformance spec.
#
# metanorma compiles documents in non-main Ractors: before the workers spawn,
# the host seals Liquid's process-global registries
# (Metanorma::Compile::RactorSeal). The released metanorma gem does not carry
# that seal yet, so the child Ruby processes of
# spec/ractor_conformance_spec.rb install this minimal equivalent for the
# globals the datastruct plugin API reads, then spawn the worker Ractor.
#
# Everything here runs in the child process's main Ractor.
module RactorHostSeal
  module_function

  # Liquid's default exception renderer is a lambda whose self is the
  # environment being sealed, which make_shareable rejects; a shareable
  # identity renderer in its place is the only substitution needed.
  IDENTITY_RENDERER = ->(exception) { exception }

  FILTER_METHOD_NAMES = Ractor.make_shareable(
    ::Set.new(
      ::Liquid::StandardFilters.public_instance_methods.map(&:to_s),
    ),
  )

  # The strainer template of the host's default environment: the filter
  # method names are pinned to a shareable Set, because a worker cannot read
  # the class's @filter_methods Set that Liquid's inherited hook creates.
  def strainer_template
    names = FILTER_METHOD_NAMES
    klass = Class.new(::Liquid::StrainerTemplate)
    klass.include(::Liquid::StandardFilters)
    klass.define_singleton_method(
      :filter_methods, Ractor.make_shareable(proc { names })
    )
    klass
  end

  def sealed_environment
    @sealed_environment ||= Ractor.make_shareable(
      ::Liquid::Environment.new.tap do |environment|
        environment.strainer_template = strainer_template
        environment.exception_renderer = IDENTITY_RENDERER
      end,
    )
  end

  # Runs +block+ with Liquid's default environment replaced by a shareable
  # one for its duration: Liquid reads Environment.default eagerly in
  # ParseContext#initialize even when an environment is passed explicitly.
  def with_shareable_liquid_default
    seal_liquid_constants
    ::Liquid::Environment
      .dangerously_override(sealed_environment) { yield }
  end

  # Liquid's own read-only constants are not frozen (I18n::DEFAULT_LOCALE
  # and friends), so a worker cannot read them. Sealing them in the main
  # Ractor is the other half of the stand-in described above; the values
  # are immutable, so nothing else in the process observes the seal.
  def seal_liquid_constants(root = ::Liquid, seen = {})
    return if root.name.nil? || seen[root.name]

    seen[root.name] = true
    root.constants(false).each do |name|
      value = begin
        root.const_get(name, false)
      rescue StandardError
        next
      end
      if value.is_a?(Module)
        seal_liquid_constants(value, seen) if
          value.name&.start_with?("#{root.name}::")
      elsif !Ractor.shareable?(value)
        begin
          root.const_set(name, Ractor.make_shareable(value))
        rescue StandardError
          nil
        end
      end
    end
  end
end
