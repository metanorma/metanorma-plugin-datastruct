# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"
require "tmpdir"

# Ractor contract (metanorma-plugin-datastruct#96): metanorma compiles
# documents in non-main Ractors, so the public API has to run there.
#
# Every example runs in a child Ruby process: once a process has spawned a
# Ractor, later examples in it can fail on lazy class-level state, so the
# suite process never creates one.
RSpec.describe "Ractor conformance" do
  SEAL_PATH = File.expand_path("support/ractor_host_seal", __dir__)

  # Runs the block inside Ractor.new in a fresh process and returns its
  # printed result. Ractor#take became Ractor#value in Ruby 4.0.
  #
  # The child process installs the host-side seal for the Asciidoctor and
  # Liquid globals the plugin's API reads (spec/support/ractor_host_seal.rb,
  # the same seal the metanorma host applies before workers spawn) in its
  # main Ractor before the worker is created.
  def in_child_ractor(args, body)
    script = +"require \"metanorma-plugin-datastruct\"\n"
    script << "require \"asciidoctor\"\n"
    script << "require \"asciidoctor/reader\"\n"
    script << "require #{SEAL_PATH.inspect}\n"
    script << "RactorHostSeal.install!\n"
    script << "ractor = Ractor.new(#{args.inspect}) { |*a| #{body} }\n"
    script << "print(RUBY_VERSION.start_with?('3.') ? " \
              "ractor.take : ractor.value)\n"

    out, err, status = Open3.capture3(RbConfig.ruby, "-Ilib", "-e", script)
    raise "#{err}#{out}" unless status.success?

    out
  end

  # The public API call: run a text preprocessor over a block in a document.
  def process_body(preprocessor)
    "document = Asciidoctor::Document.new; " \
      "document.attributes['docfile'] = 'test.adoc'; " \
      "reader = Asciidoctor::Reader.new(a[0]); " \
      "pre = Metanorma::Plugin::Datastruct::#{preprocessor}.new; " \
      "pre.process(document, reader).readlines.inspect"
  end

  # The same call in the suite process's main Ractor, for asserting that a
  # worker renders what the main Ractor renders.
  def main_ractor_result(lines, preprocessor)
    document = Asciidoctor::Document.new
    document.attributes["docfile"] = "test.adoc"
    reader = Asciidoctor::Reader.new(lines)
    Metanorma::Plugin::Datastruct.const_get(preprocessor)
      .new.process(document, reader).readlines
  end

  it "renders a yaml2text block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      yaml = File.join(dir, "data.yaml")
      File.write(yaml, "name: spaghetti\ndesc: wheat noodles\n")
      lines = [
        "[yaml2text,#{yaml},data]",
        "----",
        "=== {data.name}",
        "",
        "{data.desc}",
        "----",
      ]

      result = in_child_ractor(lines, process_body("Yaml2TextPreprocessor"))

      expect(result).to eq('["=== spaghetti", "", "wheat noodles"]')
    end
  end

  it "renders a json2text block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      json = File.join(dir, "data.json")
      File.write(json, '{ "name": "spaghetti", "desc": "wheat noodles" }')
      lines = [
        "[json2text,#{json},data]",
        "----",
        "=== {data.name}",
        "",
        "{data.desc}",
        "----",
      ]

      result = in_child_ractor(lines, process_body("Json2TextPreprocessor"))

      expect(result).to eq('["=== spaghetti", "", "wheat noodles"]')
    end
  end

  it "renders a data2text block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      yaml = File.join(dir, "data.yaml")
      File.write(yaml, "name: spaghetti\ndesc: wheat noodles\n")
      lines = [
        "[data2text,#{yaml},data]",
        "----",
        "=== {data.name}",
        "",
        "{data.desc}",
        "----",
      ]

      result = in_child_ractor(lines, process_body("Data2TextPreprocessor"))

      expect(result).to eq('["=== spaghetti", "", "wheat noodles"]')
    end
  end

  it "resolves a nested context block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      outer = File.join(dir, "outer.yaml")
      File.write(outer, "name: spaghetti\n")
      inner = File.join(dir, "inner.yaml")
      File.write(inner, "desc: wheat noodles\n")
      lines = [
        "[yaml2text,#{outer},data]",
        "----",
        "=== {data.name}",
        "",
        "[yaml2text,#{inner},nested]",
        "--",
        "{nested.desc}",
        "--",
        "----",
      ]

      result = in_child_ractor(lines, process_body("Yaml2TextPreprocessor"))

      # Same lines the main Ractor renders, tag-expansion whitespace included.
      expect(result).to eq(main_ractor_result(
        lines, "Yaml2TextPreprocessor"
      ).inspect)
    end
  end

  it "runs the custom Liquid filter and key iterator tag in a " \
     "non-main Ractor" do
    Dir.mktmpdir do |dir|
      yaml = File.join(dir, "items.yaml")
      File.write(yaml, "items:\n  a: alpha\n  b: beta\n")
      lines = [
        "[yaml2text,#{yaml},data]",
        "----",
        "{data.items.*,item,EOF}",
        "{item} = {data.items[item]}",
        "{EOF}",
        "",
        "{data.items.values[1]}",
        "----",
      ]

      result = in_child_ractor(lines, process_body("Yaml2TextPreprocessor"))

      expect(result).to eq(
        '["", "a = alpha", "", "b = beta", "", "", "beta"]',
      )
    end
  end
end
