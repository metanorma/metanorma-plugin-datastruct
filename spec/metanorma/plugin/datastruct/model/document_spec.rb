# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "metanorma-plugin-datastruct"

RSpec.describe Metanorma::Plugin::Datastruct::Model::Document do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  it "records the document file and directory attributes" do
    docfile = File.join(@dir, "sub", "doc.adoc")
    document = described_class.new(base_dir: @dir, docfile: docfile)

    expect(document.attributes["docfile"]).to eq(docfile)
    expect(document.attributes["docdir"]).to eq(File.join(@dir, "sub"))
    expect(document.base_dir).to eq(@dir)
  end

  it "defaults the document file to document.adoc in the base directory" do
    document = described_class.new(base_dir: @dir)
    expect(document.attributes["docfile"])
      .to eq(File.join(@dir, "document.adoc"))
    expect(document.attributes["docdir"]).to eq(@dir)
  end

  it "expands a relative docfile against the base directory" do
    document = described_class.new(base_dir: @dir,
                                   docfile: "sub/doc.adoc")
    expect(document.attributes["docfile"])
      .to eq(File.join(@dir, "sub", "doc.adoc"))
  end

  it "resolves files against the document directory" do
    document = described_class.new(
      base_dir: @dir,
      docfile: File.join(@dir, "nested", "doc.adoc"),
    )
    expect(document.system_path("data.yaml",
                                File.dirname(document.attributes["docfile"])))
      .to eq(File.join(@dir, "nested", "data.yaml"))
    absolute = File.join(@dir, "data.yaml")
    expect(document.system_path(absolute)).to eq(absolute)
  end

  it "provides a logger that warns" do
    document = described_class.new(base_dir: @dir)
    expect { document.logger.warn("message") }.not_to raise_error
  end
end
