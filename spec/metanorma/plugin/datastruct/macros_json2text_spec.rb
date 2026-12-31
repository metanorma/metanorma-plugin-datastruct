require "spec_helper"

RSpec.describe Metanorma::Plugin::Datastruct::Model::Source do
  it_behaves_like "structured data 2 text preprocessor" do
    let(:extension) { "json" }
    def transform_to_type(data)
      data.to_json
    end
  end
end
