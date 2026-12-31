require "bundler/setup"
require "metanorma-plugin-datastruct"
require "metanorma/plugin/datastruct/model/source"

require "metanorma-standoc"
require "rspec/matchers"
require "canon"
require "canon/rspec_matchers"
require "metanorma-core"
require "metanorma/standoc"
require "xml-c14n"

Canon::Config.configure do |config|
  config.xml.match.profile = :spec_friendly
  config.xml.match.options = { comments: :ignore }
  config.xml.diff.algorithm = :semantic
  config.xml.diff.max_node_count = 50_000
end

Dir[File.expand_path("./support/**/**/*.rb", __dir__)].sort.each do |f|
  require f
end

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end
end

BLANK_HDR = <<~"HDR".freeze
  <?xml version="1.0" encoding="UTF-8"?>
  <metanorma xmlns="https://www.metanorma.org/ns/standoc" type="semantic" version="#{Metanorma::Standoc::VERSION}" flavor="standoc">
    <bibdata type="standard">
      <title language="en" type="main">Document title</title>
      <language>en</language>
      <script>Latn</script>
      <status>
        <stage>published</stage>
      </status>
      <copyright>
        <from>#{Date.today.year}</from>
      </copyright>
      <ext>
        <doctype>standard</doctype>
        <flavor>standoc</flavor>
      </ext>
    </bibdata>
    <metanorma-extension>
      <semantic-metadata>
        <stage-published>true</stage-published>
      </semantic-metadata>
      <presentation-metadata>
        <toc-heading-levels>2</toc-heading-levels>
        <html-toc-heading-levels>2</html-toc-heading-levels>
        <doc-toc-heading-levels>2</doc-toc-heading-levels>
        <pdf-toc-heading-levels>2</pdf-toc-heading-levels>
      </presentation-metadata>
    </metanorma-extension>
HDR

def strip_guid(xml)
  xml
    .gsub(%r{ id="_[^"]+"}, ' id="_"')
    .gsub(%r{ target="_[^"]+"}, ' target="_"')
    .gsub(%r{<fetched>[^<]+</fetched>}, "<fetched/>")
    .gsub(%r{ schema-version="[^"]+"}, "")
end

def xml_string_content(xml)
  strip_guid(Xml::C14n.format(Nokogiri::XML(xml).to_s))
end

# The plugin's model-front-end preprocessing runs before the host parses the
# source: the plugin expands its structured-text directives into AsciiDoc and
# the host's model input reader parses the result into semantic XML
# (the released metanorma gem carries no datastruct extension).
def metanorma_process(input)
  expanded = Metanorma::Plugin::Datastruct::Model::Source
    .new(model_document)
    .process(inline_includes(input))
  Metanorma::Input::Document.new
    .process(expanded, "test.adoc", :standoc, type: :standoc)
end

def model_document
  dir = Dir.pwd
  Metanorma::Plugin::Datastruct::Model::Document.new(
    base_dir: dir, docfile: File.join(dir, "test.adoc"),
  )
end

# The model front end's source builder resolves include:: directives and runs
# the before_parse hook on each included file; inline them here so the
# standalone expansion sees the same sources.
def inline_includes(text, dir = Dir.pwd, seen = [])
  text.each_line.map do |line|
    match = /\Ainclude::([^\[]+)\[\]\s*\z/.match(line)
    next line unless match

    path = File.expand_path(match[1], dir)
    next line if !File.file?(path) || seen.include?(path)

    inline_includes(File.read(path), File.dirname(path), seen + [path])
  end.join
end

def assets_path(path)
  File.join(File.expand_path("./assets", __dir__), path)
end
