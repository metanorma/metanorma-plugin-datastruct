# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "metanorma-plugin-datastruct"

RSpec.describe Metanorma::Plugin::Datastruct::ModelHook do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  def document_context
    Struct.new(:base_dir, :docfile, :attributes).new(
      @dir, File.join(@dir, "doc.adoc"), {}
    )
  end

  it "registers a before_parse hook with Ceradoc" do
    hooks = Ceradoc::Hooks.list(:before_parse)
    hook = hooks.find { |entry| entry[:id] == described_class::HOOK_NAME }
    expect(hook).not_to be_nil
    expect(hook[:priority]).to eq(described_class::PRIORITY)
  end

  it "leaves text unchanged for non-AsciiDoc formats" do
    text = "[yaml2text,data.yaml,data]\n----\n{data.name}\n----\n"
    expect(described_class.call(text, :markdown)).to eq(text)
  end

  it "leaves text unchanged without a document source context" do
    text = "[yaml2text,data.yaml,data]\n----\n{data.name}\n----\n"
    expect(described_class.call(text, :asciidoc)).to eq(text)
  end

  it "expands directives for a document context and keeps its document state" do
    File.write(File.join(@dir, "data.yaml"), "name: spaghetti\n")
    context = document_context

    text = <<~ADOC
      [yaml2text,data.yaml,data]
      ----
      === {data.name}
      ----
    ADOC
    expect(described_class.process(text, context)).to eq("=== spaghetti\n")

    document = context.attributes.fetch(
      described_class::CONTEXT_ATTRIBUTE,
    )
    expect(document).to be_a(
      Metanorma::Plugin::Datastruct::Model::Document,
    )
  end

  it "reuses anchor source blocks accumulated in the document context" do
    context = document_context

    first = "[[abc]]\n----\n- lorem\n- ipsum\n----\n"
    described_class.process(first, context)
    second = <<~ADOC
      [yaml2text,#abc,data]
      ----
      The length of the array is {data.size}.
      ----
    ADOC
    expect(described_class.process(second, context))
      .to eq("The length of the array is 2.\n")
  end
end
