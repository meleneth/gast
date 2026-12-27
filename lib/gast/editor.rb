# frozen_string_literal: true

module GAST
  class Editor
    attr_reader :document

    def initialize(document)
      @document = document
    end

    def apply(&block)
      raise ArgumentError, "an intent block is required" unless block

      root = ScopeEditor.new(self, [])
      root.instance_exec(root, &block)
      document
    end

    def update(document)
      @document = document
    end
  end

  class ScopeEditor
    def initialize(session, path)
      @session, @path = session, path
    end

    # Omitted constraints/options are left alone. requirements: [] explicitly
    # removes constraints. All given options are independently reconciled.
    def gem(name, *versions, requirements: nil, **options)
      raise ArgumentError, "gem name must be a nonempty String" unless name.is_a?(String) && !name.empty?
      raise ArgumentError, "use positional versions or requirements:, not both" if requirements && !versions.empty?

      desired = requirements || (versions unless versions.empty?)
      if desired && (!desired.is_a?(Array) || !desired.all? { |value| value.is_a?(String) })
        raise ArgumentError, "requirements must be strings"
      end

      call = select_call(:gem, name: name)
      if call
        arguments = Arguments.new(document, call)
        arguments.ensure_positionals([name, *desired]) if desired
        update(arguments.ensure_options(options).apply)
      else
        insert(render_call(:gem, [name, *(desired || [])], options))
      end
      self
    end

    def without_gem(name)
      raise ArgumentError, "gem name must be a nonempty String" unless name.is_a?(String) && !name.empty?

      call = select_call(:gem, name: name)
      remove(call) if call
      self
    end

    def ruby(*values, **options)
      # Bundler permits a version argument OR a file option, never both.
      if options.key?(:file) && !options[:file].nil? && !values.empty?
        raise ArgumentError, "ruby version and file: are mutually exclusive"
      end

      if !values.empty?
        call = select_call(:ruby)
        update(Arguments.new(document, call).without_option(:file).apply) if call
        singleton(:ruby, values, options)
      elsif options[:file]
        singleton(:ruby, [], options)
        call = select_call(:ruby)
        update(Arguments.new(document, call).ensure_positionals([]).apply)
        self
      else
        singleton(:ruby, values, options)
      end
    end

    def gemspec(**options)
      singleton(:gemspec, [], options)
    end

    def source(url, **options, &block)
      return scoped(:source, [url], options, &block) if block

      singleton(:source, [url], options)
    end

    %i[group platforms platform git path].each do |kind|
      define_method(kind) do |*values, **options, &block|
        scoped(kind, values, options, &block)
      end
    end

    private

    def document = @session.document
    def update(candidate) = @session.update(candidate)

    def current_scope
      @path.reduce(nil) do |parent, (kind, values)|
        find_scope(parent ? parent.nodes : document.nodes, kind, values) ||
          raise(Unsupported, "scope no longer exists: #{kind} #{values.inspect}")
      end
    end

    def nodes
      current_scope&.nodes || document.nodes
    end

    def singleton(kind, values, options)
      call = select_call(kind)
      if call
        arguments = Arguments.new(document, call)
        arguments.ensure_positionals(values) unless values.empty?
        update(arguments.ensure_options(options).apply)
      else
        insert(render_call(kind, values, options))
      end
      self
    end

    def scoped(kind, values, options, &block)
      raise ArgumentError, "scope requires an intent block" unless block

      call = find_scope(nodes, kind, values)
      if call
        update(Arguments.new(document, call).ensure_options(options).apply)
      else
        insert("#{render_call(kind, values, options)} do#{document.newline}end")
      end
      child = self.class.new(@session, @path + [[kind, values]])
      child.instance_exec(child, &block)
      self
    end

    def select_call(kind, name: nil)
      matches = nodes.grep(Call).reject { |node| node.is_a?(Scope) }.select { |node| node.kind == kind }
      if name
        if matches.any? { |node| node.values.first.equal?(Literal::DYNAMIC) || node.values.empty? }
          raise Unsupported, "dynamic gem name prevents unambiguous selection"
        end
        matches = matches.select { |node| node.values.first == name }
      end
      reject_opaque(nodes, kind, name)
      unique(matches, [kind, name].compact.join(" "))
    end

    def find_scope(children, kind, values)
      # A scope may not be identified by evaluated expressions.
      normalized = ScopeIdentity.kind(kind)
      reject_opaque(children, normalized)
      reject_opaque(children, :platform) if normalized == :platforms
      matches = children.grep(Scope).select { |node| ScopeIdentity.kind(node.kind) == normalized }
      if matches.any? { |node| node.values.include?(Literal::DYNAMIC) }
        raise Unsupported, "dynamic #{kind} scope"
      end
      identity = ScopeIdentity.key(kind, values)
      unique(matches.select { |node| node.identity == identity }, "#{kind} #{values.inspect}")
    end

    def reject_opaque(children, kind, name = nil)
      possible = children.grep(Opaque).flat_map { |node| node.calls(kind) }
      if name
        possible = possible.select do |call|
          value = Literal.read(call.arguments&.arguments&.first)
          value.equal?(Literal::DYNAMIC) || value == name
        end
      end
      raise Unsupported, "#{kind} declaration in opaque Ruby; scope is not statically editable" unless possible.empty?
    end

    def unique(matches, description)
      raise Ambiguous, "multiple declarations for #{description}" if matches.length > 1

      matches.first
    end

    def render_call(kind, values, options)
      arguments = values.map { |value| Literal.render(value) }
      arguments << Arguments.render_options(options) unless options.empty?
      arguments.empty? ? kind.to_s : "#{kind} #{arguments.join(', ')}"
    end

    def insert(statement)
      scope = current_scope
      if scope
        closing = scope.syntax.block.closing_loc
        at = document.line_start(closing.start_offset) || 0
        indent = document.slice(at, closing.start_offset)
        raise Unsupported, "cannot insert into inline block" unless indent.match?(/\A[ \t]*\z/) &&
                                                                    closing.slice == "end"

        first = scope.nodes.first
        child_indent = first && indentation(first.location.start_offset)
        child_indent = indent + "  " unless child_indent && child_indent.start_with?(indent) &&
                                             child_indent.length > indent.length
        text = statement.split(document.newline).map { |line| child_indent + line }.join(document.newline)
        update(document.replace(at, at, text + document.newline))
      else
        at = document.end_offset
        separator = at.zero? || document.slice(at - 1, at) == "\n" ? "" : document.newline
        update(document.replace(at, at, separator + statement + document.newline))
      end
    end

    def indentation(offset)
      start = document.line_start(offset) || 0
      prefix = document.slice(start, offset)
      prefix if prefix.match?(/\A[ \t]*\z/)
    end

    def remove(call)
      raise Unsupported, "cannot remove a heredoc declaration" if Syntax.heredoc?(call.syntax)

      start, finish = call.location.start_offset, call.location.end_offset
      line_start = document.line_start(start) || 0
      line_end = document.line_end(finish)
      suffix = document.slice(finish, line_end)
      unless indentation(start) && suffix.match?(/\A[ \t\r]*(?:#[^\n]*)?\z/) &&
             !document.comment_between?(start, finish)
        raise Unsupported, "cannot remove a declaration with shared syntax or internal comments"
      end
      if suffix.lstrip.start_with?("#")
        comment = finish + suffix.b.index("#")
        update(document.replace(start, comment, ""))
      else
        last = line_end < document.to_source.bytesize ? line_end + 1 : line_end
        update(document.replace(line_start, last, ""))
      end
    end
  end
end
