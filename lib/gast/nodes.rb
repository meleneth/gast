# frozen_string_literal: true

module GAST
  # Static literal decoding only. Never evaluates the Gemfile.
  module Literal
    DYNAMIC = Object.new.freeze

    def self.read(node)
      case node
      when Prism::StringNode then node.unescaped
      when Prism::SymbolNode then node.unescaped.to_sym
      when Prism::TrueNode then true
      when Prism::FalseNode then false
      when Prism::NilNode then nil
      when Prism::IntegerNode then node.value
      when Prism::FloatNode then node.value
      when Prism::ArrayNode
        values = node.elements.map { |element| read(element) }
        values.include?(DYNAMIC) ? DYNAMIC : values
      else DYNAMIC
      end
    end

    def self.render(value)
      case value
      when String, Symbol, Integer, TrueClass, FalseClass, NilClass
        value.inspect
      when Float
        raise Unsupported, "non-finite numeric literal" unless value.finite?

        value.inspect
      when Array
        "[#{value.map { |element| render(element) }.join(", ")}]"
      else
        raise Unsupported, "not a supported Ruby literal: #{value.inspect}"
      end
    end
  end

  module Syntax
    def self.heredoc?(node)
      opening = node.respond_to?(:opening_loc) && node.opening_loc
      (opening && opening.slice.start_with?("<<")) ||
        node.compact_child_nodes.any? { |child| heredoc?(child) }
    end
  end

  module ScopeIdentity
    SETS = %i[group platforms].freeze

    def self.kind(kind)
      kind == :platform ? :platforms : kind
    end

    def self.key(kind, values)
      normalized = self.kind(kind)
      if SETS.include?(normalized)
        unless values.all? { |value| value.is_a?(String) || value.is_a?(Symbol) }
          raise Unsupported, "nonliteral #{kind} names"
        end
        values = values.map(&:to_s).uniq.sort
      end
      [normalized, values]
    end
  end

  class Node
    attr_reader :syntax

    def initialize(syntax)
      @syntax = syntax
    end

    def location = syntax.location
    def to_source = location.slice
    def calls(name) = []
    def dependencies = []
  end

  class Opaque < Node
    # Detect potentially relevant declarations inside unsupported control flow.
    def calls(name)
      visit(syntax, name)
    end

    private

    def visit(node, name)
      own = node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == name ? [node] : []
      own + node.compact_child_nodes.flat_map { |child| visit(child, name) }
    end
  end

  class Call < Node
    def kind = syntax.name
    def arguments = syntax.arguments&.arguments || []
    def keyword_hash
      arguments.last if arguments.last.is_a?(Prism::KeywordHashNode) ||
                        arguments.last.is_a?(Prism::HashNode)
    end

    def positional = keyword_hash ? arguments[0...-1] : arguments
    def values = positional.map { |node| Literal.read(node) }
    def calls(name) = kind == name ? [syntax] : []
  end

  class Dependency < Call
    def name = values.first
    def requirements = values.drop(1)
    def dependencies = [self]
  end

  class Scope < Call
    def identity = ScopeIdentity.key(kind, values)
    def nodes = Nodes.wrap(syntax.block.body).freeze
    def dependencies = nodes.flat_map(&:dependencies)
  end

  module Nodes
    SCOPES = %i[group platforms platform source git path install_if].freeze

    def self.wrap(statements)
      return [] unless statements
      return [classify(statements)] unless statements.is_a?(Prism::StatementsNode)

      statements.body.map { |node| classify(node) }
    end

    def self.classify(node)
      return Opaque.new(node) unless node.is_a?(Prism::CallNode) && node.receiver.nil?

      if node.block
        return Scope.new(node) if SCOPES.include?(node.name) && node.block.is_a?(Prism::BlockNode)

        return Opaque.new(node)
      end
      return Dependency.new(node) if node.name == :gem

      return Call.new(node) if %i[source ruby gemspec].include?(node.name)

      Opaque.new(node)
    end
  end
end
