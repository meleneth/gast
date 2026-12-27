# frozen_string_literal: true

module GAST
  class Document
    attr_reader :nodes, :comments

    def initialize(source)
      @source = source.dup.freeze
      input = source.dup
      input.force_encoding(Encoding::UTF_8) if input.encoding == Encoding::BINARY
      @parsed = Prism.parse(input)
      unless @parsed.success?
        raise ParseError, @parsed.errors.map(&:message).join("; ")
      end

      @nodes = Nodes.wrap(@parsed.value.statements).freeze
      @comments = @parsed.comments.freeze
    end

    def to_source = @source
    def edit(&block) = Editor.new(self).apply(&block)
    def gems = nodes.flat_map(&:dependencies).freeze
    def newline = @source.include?("\r\n") ? "\r\n" : "\n"
    def end_offset = @parsed.data_loc&.start_offset || @source.bytesize

    def write(path)
      File.binwrite(path, to_source)
      self
    end

    def slice(start, finish)
      @source.byteslice(start...finish)
    end

    # Edits are to original byte offsets; the candidate is parsed before publication.
    def replace(start, finish, text)
      rewrite([[start, finish, text]])
    end

    def rewrite(changes)
      return self if changes.empty?

      cursor = 0
      output = String.new(encoding: Encoding::BINARY)
      changes.each_with_index.sort_by { |(start, finish, _), index| [start, finish, index] }.each do |(start, finish, text), _|
        unless cursor <= start && start <= finish && finish <= @source.bytesize
          raise Unsupported, "invalid or overlapping byte ranges"
        end

        output << @source.b.byteslice(cursor...start) << text.b
        cursor = finish
      end
      output << @source.b.byteslice(cursor..)
      self.class.new(output.force_encoding(@source.encoding))
    end

    def line_start(offset)
      return 0 if offset.zero?

      (@source.b.rindex("\n", offset - 1) || -1) + 1
    end

    def line_end(offset)
      @source.b.index("\n", offset) || @source.bytesize
    end

    def comment_between?(start, finish)
      comments.any? { |comment| comment.location.start_offset < finish && comment.location.end_offset > start }
    end

  end
end
