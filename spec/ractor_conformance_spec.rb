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
  # The child process installs the host-side seal for Liquid's
  # process-global registries (spec/support/ractor_host_seal.rb, the
  # Liquid part of the seal metanorma applies before workers spawn) in its
  # main Ractor before the worker is created.
  def in_child_ractor(args, body)
    script = +"require \"metanorma-plugin-datastruct\"\n"
    script << "require \"metanorma/plugin/datastruct/model/source\"\n"
    script << "require \"metanorma/plugin/datastruct/model/document\"\n"
    script << "require #{SEAL_PATH.inspect}\n"
    script << "RactorHostSeal.with_shareable_liquid_default do\n"
    script << "  ractor = Ractor.new(*#{args.inspect}) { |*a| #{body} }\n"
    script << "  print(RUBY_VERSION.start_with?('3.') ? " \
              "ractor.take : ractor.value)\n"
    script << "end\n"

    out, err, status = Open3.capture3(RbConfig.ruby, "-Ilib", "-e", script)
    raise "#{err}#{out}" unless status.success?

    out
  end

  # The public API call: the model front end's source preprocessing over a
  # document in the worker's directory.
  def process_body
    "document = Metanorma::Plugin::Datastruct::Model::Document" \
      ".new(base_dir: a[0], docfile: File.join(a[0], \"document.adoc\")); " \
      "Metanorma::Plugin::Datastruct::Model::Source.new(document)" \
      ".process(a[1])"
  end

  it "renders a yaml2text block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "data.yaml"),
                 "name: spaghetti\ndesc: wheat noodles\n")
      source = <<~ADOC
        [yaml2text,data.yaml,data]
        ----
        === {data.name}

        {data.desc}
        ----
      ADOC

      result = in_child_ractor([dir, source], process_body)

      expect(result).to eq("=== spaghetti\n\nwheat noodles\n")
    end
  end

  it "renders a json2text block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "data.json"),
                 '{ "name": "spaghetti", "desc": "wheat noodles" }')
      source = <<~ADOC
        [json2text,data.json,data]
        ----
        === {data.name}

        {data.desc}
        ----
      ADOC

      result = in_child_ractor([dir, source], process_body)

      expect(result).to eq("=== spaghetti\n\nwheat noodles\n")
    end
  end

  it "renders a data2text block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "data.yaml"),
                 "name: spaghetti\ndesc: wheat noodles\n")
      source = <<~ADOC
        [data2text,data.yaml,data]
        ----
        === {data.name}

        {data.desc}
        ----
      ADOC

      result = in_child_ractor([dir, source], process_body)

      expect(result).to eq("=== spaghetti\n\nwheat noodles\n")
    end
  end

  it "resolves a nested context block in a non-main Ractor" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "outer.yaml"), "name: spaghetti\n")
      File.write(File.join(dir, "inner.yaml"), "desc: wheat noodles\n")
      source = <<~ADOC
        [yaml2text,outer.yaml,data]
        ----
        === {data.name}

        [yaml2text,inner.yaml,nested]
        --
        {nested.desc}
        --
        ----
      ADOC

      result = in_child_ractor([dir, source], process_body)

      expect(result).to include("=== spaghetti")
      expect(result).to include("wheat noodles")
      expect(result).not_to include("[yaml2text")
    end
  end

  it "runs the custom Liquid filter and key iterator tag in a " \
     "non-main Ractor" do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "items.yaml"),
                 "items:\n  a: alpha\n  b: beta\n")
      source = <<~ADOC
        [yaml2text,items.yaml,data]
        ----
        {data.items.*,item,EOF}
        {item} = {data.items[item]}
        {EOF}

        {data.items.values[1]}
        ----
      ADOC

      result = in_child_ractor([dir, source], process_body)

      expect(result).to include("a = alpha")
      expect(result).to include("b = beta")
      expect(result).to include("beta")
    end
  end
end
