# frozen_string_literal: true

require "prism"
require_relative "gast/version"
require_relative "gast/nodes"
require_relative "gast/document"
require_relative "gast/arguments"
require_relative "gast/editor"

module GAST
  class Error < ArgumentError; end
  class ParseError < Error; end
  class Ambiguous < Error; end
  class Unsupported < Error; end

  def self.parse(source)
    Document.new(source)
  end

  def self.parse_file(path)
    parse(File.binread(path))
  end

  def self.build(&block)
    parse("").edit(&block)
  end
end
