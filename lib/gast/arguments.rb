# frozen_string_literal: true

module GAST
  # Plans surgical changes against one snapshot. Existing unspecified arguments
  # and options are never regenerated.
  class Arguments
    def initialize(document, call)
      @document, @call = document, call
      @changes = []
    end

    def ensure_positionals(desired)
      current = @call.positional
      common = [current.length, desired.length].min
      common.times { |index| ensure_literal(current[index], desired[index]) }

      if desired.length > current.length
        extra = desired.drop(current.length).map { |value| Literal.render(value) }.join(", ")
        if @call.keyword_hash
          at = @call.keyword_hash.location.start_offset
          change(at, at, "#{extra}, ")
        else
          append_arguments(extra)
        end
      elsif current.length > desired.length
        remove_tail(current, desired.length)
      end
      self
    end

    def ensure_options(options)
      return self if options.empty?

      hash = @call.keyword_hash
      if hash
        pairs = hash.elements
        unless pairs.all? { |pair| pair.is_a?(Prism::AssocNode) && Literal.read(pair.key).is_a?(Symbol) }
          raise Unsupported, "dynamic or non-keyword options"
        end
        missing = options.reject do |key, value|
          matches = pairs.select { |pair| Literal.read(pair.key) == key }
          raise Ambiguous, "duplicate option #{key}" if matches.length > 1
          next false if matches.empty?

          ensure_literal(matches.first.value, value)
          true
        end
        unless missing.empty?
          text = render_options(missing)
          if pairs.empty?
            at = hash.location.start_offset + 1
            change(at, at, text)
          else
            at = pairs.last.location.end_offset
            change(at, at, ", #{text}")
          end
        end
      else
        append_arguments(render_options(options))
      end
      self
    end

    def without_option(key)
      hash = @call.keyword_hash
      return self unless hash

      pairs = hash.elements
      unless pairs.all? { |pair| pair.is_a?(Prism::AssocNode) && Literal.read(pair.key).is_a?(Symbol) }
        raise Unsupported, "dynamic or non-keyword options"
      end
      matches = pairs.each_index.select { |index| Literal.read(pairs[index].key) == key }
      raise Ambiguous, "duplicate option #{key}" if matches.length > 1
      return self if matches.empty?

      index = matches.first
      pair = pairs.fetch(index)
      if Literal.read(pair.value).equal?(Literal::DYNAMIC) || Syntax.heredoc?(pair)
        raise Unsupported, "cannot remove a dynamic option"
      end
      if pairs.length == 1
        start = @call.positional.last&.location&.end_offset ||
          @call.syntax.opening_loc&.end_offset || @call.syntax.message_loc.end_offset
        finish = hash.location.end_offset
        if @call.positional.empty? && (closing = @call.syntax.closing_loc)
          # With no surviving arguments, a parenthesized trailing comma must go too.
          finish = closing.start_offset
        end
      elsif index < pairs.length - 1
        start = pair.location.start_offset
        finish = pairs[index + 1].location.start_offset
      else
        start = pairs[index - 1].location.end_offset
        finish = pair.location.end_offset
      end
      change(start, finish, "")
      self
    end

    def apply
      @document.rewrite(@changes)
    end

    def self.render_options(options)
      options.map do |key, value|
        raise Unsupported, "unsupported option key: #{key.inspect}" unless key.is_a?(Symbol) && key.match?(/\A[a-zA-Z_][a-zA-Z_0-9]*\z/)

        "#{key}: #{Literal.render(value)}"
      end.join(", ")
    end

    private

    def render_options(options) = self.class.render_options(options)

    def ensure_literal(node, value)
      old = Literal.read(node)
      return if old == value
      raise Unsupported, "cannot replace a dynamic expression" if old.equal?(Literal::DYNAMIC)
      raise Unsupported, "cannot replace a heredoc" if Syntax.heredoc?(node)

      spelling = Literal.render(value)
      if node.is_a?(Prism::StringNode) && value.is_a?(String) &&
         node.location.slice.start_with?("'") && !value.match?(/[\\'\r\n]/)
        spelling = "'#{value}'"
      end
      change(node.location.start_offset, node.location.end_offset, spelling)
    end

    def append_arguments(text)
      last = @call.arguments.last
      if last
        at = last.location.end_offset
        change(at, at, ", #{text}")
      elsif (opening = @call.syntax.opening_loc)
        at = opening.end_offset
        change(at, at, text)
      else
        at = @call.syntax.message_loc.end_offset
        change(at, at, " #{text}")
      end
    end

    def remove_tail(current, keep)
      if current.drop(keep).any? { |node| Literal.read(node).equal?(Literal::DYNAMIC) || Syntax.heredoc?(node) }
        raise Unsupported, "cannot remove a dynamic expression or heredoc"
      end

      first = current.fetch(keep)
      last = current.last
      if keep.positive?
        start = current[keep - 1].location.end_offset
        finish = last.location.end_offset
      elsif @call.keyword_hash
        start = first.location.start_offset
        finish = @call.keyword_hash.location.start_offset
      else
        start = first.location.start_offset
        finish = last.location.end_offset
      end
      change(start, finish, "")
    end

    def change(start, finish, text)
      raise Unsupported, "edit would remove a comment" if @document.comment_between?(start, finish)

      @changes << [start, finish, text]
    end
  end
end
