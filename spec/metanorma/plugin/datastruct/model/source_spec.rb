# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require "metanorma-plugin-datastruct"

RSpec.describe Metanorma::Plugin::Datastruct::Model::Source do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  let(:docfile) { File.join(@dir, "doc.adoc") }

  let(:document) do
    Metanorma::Plugin::Datastruct::Model::Document.new(
      base_dir: @dir,
      docfile: docfile,
    )
  end

  subject(:source) { described_class.new(document) }

  def write_file(name, content)
    path = File.join(@dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  it "is a no-op on source without structured-text directives" do
    text = "= Title\n\n== Section\n\nPlain paragraph.\n"
    expect(source.process(text)).to eq(text)
  end

  it "expands a yaml2text block relative to the document directory" do
    write_file("data.yaml", "name: spaghetti\ndesc: wheat noodles\n")
    text = <<~ADOC
      [yaml2text,data.yaml,data]
      ----
      === {data.name}

      {data.desc}
      ----
    ADOC
    expect(source.process(text)).to eq("=== spaghetti\n\nwheat noodles\n")
  end

  it "expands a json2text block and the keyiterator/values syntax" do
    write_file("data.json", '{"items": {"a": "alpha", "b": "beta"}}')
    text = <<~ADOC
      [json2text,data.json,data]
      ----
      {data.items.*,item,EOF}
      {item} = {data.items[item]}
      {EOF}

      {data.items.values[1]}
      ----
    ADOC
    result = source.process(text)
    expect(result).to include("a = alpha")
    expect(result).to include("b = beta")
    expect(result).to include("beta")
    expect(result).not_to include("[json2text")
  end

  it "expands a data2text block with multiple contexts and mixed formats" do
    write_file("strings.yaml", "name: spaghetti\n")
    write_file("strings.json", '{"color": "red"}')
    text = <<~ADOC
      [data2text,item1=strings.yaml,item2=strings.json]
      ----
      {item1.name} is {item2.color}
      ----
    ADOC
    expect(source.process(text)).to eq("spaghetti is red\n")
  end

  it "expands a data2text block with a single name=path argument" do
    write_file("strings.yaml", "name: spaghetti\n")
    text = <<~ADOC
      [data2text,data=strings.yaml]
      ----
      Name: {data.name}
      ----
    ADOC
    expect(source.process(text)).to eq("Name: spaghetti\n")
  end

  it "loads a nested structured-text block into its own context" do
    write_file("outer.yaml", "name: spaghetti\n")
    write_file("inner.yaml", "desc: wheat noodles\n")
    text = <<~ADOC
      [yaml2text,outer.yaml,data]
      ----
      === {data.name}

      [yaml2text,inner.yaml,nested]
      --
      {nested.desc}
      --
      ----
    ADOC
    result = source.process(text)
    expect(result).to include("=== spaghetti")
    expect(result).to include("wheat noodles")
    expect(result).not_to include("[yaml2text")
  end

  it "loads data from an anchored source block in the same text" do
    text = <<~ADOC
      [[abc]]
      ----
      - lorem
      - ipsum
      - dolor
      ----

      [yaml2text,#abc,data]
      ----
      The length of the array is {data.size}.
      ----
    ADOC
    result = source.process(text)
    expect(result).to include("[[abc]]")
    expect(result).to include("The length of the array is 3.")
  end

  it "loads JSON data from an anchored source block" do
    text = <<~ADOC
      [source#def,json]
      ----
      {"a": "b"}
      ----

      [json2text,#def,data]
      ----
      a: {data.a}
      ----
    ADOC
    expect(source.process(text)).to include("a: b")
  end

  it "loads anchored source blocks from an included file" do
    write_file("file1.adoc", "[[abc]]\n----\n- lorem\n- ipsum\n- dolor\n----\n")
    text = <<~ADOC
      include::file1.adoc[]

      [yaml2text,#abc,data]
      ----
      The length of the array is {data.size}.
      ----
    ADOC
    expect(source.process(text)).to include("The length of the array is 3.")
  end

  it "loads files with the load_file filter relative to the document" do
    write_file("parent.json",
               '{"paths": ["nested.yaml"], "foo": "bar"}')
    write_file("nested.yaml", "shape: circle\ncolor: red\n")
    text = <<~ADOC
      [data2text,parent=parent.json]
      ----
      {% for path in parent.paths %}
      {% assign data = path | load_file %}
      {{ data.shape }} has color {{ data.color }}.
      {% endfor %}
      ----
    ADOC
    expect(source.process(text)).to include("circle has color red.")
  end

  it "loads a Liquid template from the template option" do
    write_file("strings.yaml", "name: spaghetti\n")
    write_file("_template.liquid", "Name: {{ data.name }}\n")
    text = <<~ADOC
      [data2text,data=strings.yaml,template=_template.liquid]
      ----
      ----
    ADOC
    expect(source.process(text)).to eq("Name: spaghetti\n")
  end

  it "resolves include_path for Liquid includes" do
    write_file("strings.yaml", "name: spaghetti\n")
    write_file("templates/_part.liquid", "Included {{ data.name }}\n")
    text = <<~ADOC
      [data2text,data=strings.yaml,include_path=templates]
      ----
      {% include 'part' %}
      ----
    ADOC
    expect(source.process(text)).to include("Included spaghetti")
  end

  it "drops a block whose data file is invalid JSON" do
    write_file("invalid.json", "{")
    text = <<~ADOC
      [json2text,invalid.json,data]
      ----
      == {data.name}
      ----
    ADOC
    expect(source.process(text)).not_to include("[json2text")
  end
end
