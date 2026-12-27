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

  # Apply intent to an existing file, writing only when the bytes change.
  def self.edit_file(path, &block)
    original = parse_file(path)
    edited = original.edit(&block)
    edited.write(path) unless edited.to_source == original.to_source
    edited
  end

  def self.build(&block)
    parse("").edit(&block)
  end
end
