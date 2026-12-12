source "https://rubygems.org"

# Specify your gem's dependencies in metanorma-plugin-datastruct.gemspec
gemspec

eval_gemfile("Gemfile.devel") if File.exist?("Gemfile.devel")

gem "canon"
# The consolidated gem carries metanorma-standoc's body; the released
# line is consumed here so the plugin tests the contract users get.
gem "metanorma"
gem "rake", "~> 13"
gem "rspec"
gem "rubocop"
gem "rubocop-performance"
gem "rubocop-rake"
gem "rubocop-rspec"
gem "simplecov"
gem "timecop"
gem "vcr"
gem "webmock"
