# frozen_string_literal: true

require_relative "lib/gast/version"

Gem::Specification.new do |spec|
  spec.name = "gast"
  spec.version = GAST::VERSION
  spec.authors = ["Meleneth"]
  spec.email = ["meleneth@gmail.com"]
  spec.summary = "Lossless, intent-driven Gemfile source transformations"
  spec.homepage = "https://github.com/meleneth/gast"
  spec.metadata["source_code_uri"] = spec.homepage
  spec.required_ruby_version = ">= 3.2"
  spec.files = Dir["lib/**/*.rb", "README.md"]
  spec.require_paths = ["lib"]
  spec.add_dependency "prism", ">= 1.7", "< 3"
end
