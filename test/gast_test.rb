# frozen_string_literal: true

require "gast"

# Dependency-free executable contract suite; usable on native Ruby and Ruby WASM.
module Contract
  class << self
    attr_reader :count, :assertions

    def test(name)
      @count = (@count || 0) + 1
      yield
      puts "PASS #{name}"
    rescue Exception => error
      warn "FAIL #{name}: #{error.class}: #{error.message}"
      raise
    end

    def equal(expected, actual)
      @assertions = (@assertions || 0) + 1
      raise "expected #{expected.inspect}, got #{actual.inspect}" unless expected == actual
    end

    def raises(type)
      @assertions = (@assertions || 0) + 1
      begin
        yield
      rescue type
        return
      end
      raise "expected #{type}"
    end
  end
end

C = Contract

C.test("lossless original bytes, with non-ASCII, CRLF, comments and arbitrary Ruby") do
  source = "# café\r\nsource 'https://rubygems.org'\r\n\r\n" \
           "gem('rails', '~> 8.0') # comment\r\n" \
           "if ENV['CI']\r\n  gem 'coverage'\r\nend\r\n" \
           "gemspec"
  C.equal(source, GAST.parse(source).to_source)
  C.equal(source.b, GAST.parse(source.b).to_source)
end

C.test("build and edit share intent; reapplication is byte-identical") do
  intent = proc do
    source "https://rubygems.org"
    ruby "3.4.0"
    gem "rails", "~> 8.0"
    gem "prism", require: false
    group :development, :test do
      gem "rspec"
      platforms :ruby do
        gem "debug"
      end
    end
    source "https://gems.example.com" do
      gem "internal", "1.2"
    end
    gemspec
  end
  document = GAST.build(&intent)
  C.equal(<<~GEMFILE, document.to_source)
    source "https://rubygems.org"
    ruby "3.4.0"
    gem "rails", "~> 8.0"
    gem "prism", require: false
    group :development, :test do
      gem "rspec"
      platforms :ruby do
        gem "debug"
      end
    end
    source "https://gems.example.com" do
      gem "internal", "1.2"
    end
    gemspec
  GEMFILE
  C.equal(document.to_source, document.edit(&intent).to_source)
  C.equal(%w[rails prism rspec debug internal], document.gems.map(&:name))
end

C.test("update only specified requirement and option, preserve quote style and trivia") do
  source = "# keep\ngem( 'rails',  '~> 7.2', require: false, git: ORIGIN ) # keep too\n"
  document = GAST.parse(source)
  intent = proc { gem "rails", "~> 8.0", require: true }
  expected = source.sub("~> 7.2", "~> 8.0").sub("require: false", "require: true")
  edited = document.edit(&intent)
  C.equal(expected, edited.to_source)
  C.equal(expected, edited.edit(&intent).to_source)
  C.equal(source, document.to_source)
end

C.test("insert missing requirements and options together; retain trailing commas") do
  source = "gem('rack',)\n"
  intent = proc { gem "rack", ">= 3", "< 4", require: false }
  edited = GAST.parse(source).edit(&intent)
  C.equal("gem('rack', \">= 3\", \"< 4\", require: false,)\n", edited.to_source)
  C.equal(edited.to_source, edited.edit(&intent).to_source)
end

C.test("merge options while retaining unspecified dynamic values") do
  source = "gem 'rack', git: ORIGIN, branch: 'main'\n"
  intent = proc { gem "rack", "~> 3", require: false, branch: "stable" }
  expected = "gem 'rack', \"~> 3\", git: ORIGIN, branch: 'stable', require: false\n"
  edited = GAST.parse(source).edit(&intent)
  C.equal(expected, edited.to_source)
  C.equal(expected, edited.edit(&intent).to_source)
end

C.test("explicit hash options") do
  source = "gem('rack', {require: false})\n"
  expected = "gem('rack', {require: true, group: :test})\n"
  C.equal(expected, GAST.parse(source).edit { gem "rack", require: true, group: :test }.to_source)
end

C.test("explicit empty requirements; unspecified requirements remain untouched") do
  document = GAST.parse("gem 'rack', '~> 3', require: false\n")
  C.equal("gem 'rack', '~> 3', require: true\n", document.edit { gem "rack", require: true }.to_source)
  C.equal("gem 'rack', require: false\n", document.edit { gem "rack", requirements: [] }.to_source)
end

C.test("nested scope retains indentation, comments and existing group options") do
  document = GAST.parse("group :test, optional: true do\r\n\t# tools\r\n\tgem 'rspec'\r\nend\r\n")
  intent = proc do
    group :test do
      gem "rspec", "~> 3"
      gem "simplecov", require: false
    end
  end
  expected = "group :test, optional: true do\r\n\t# tools\r\n\tgem 'rspec', \"~> 3\"\r\n\tgem \"simplecov\", require: false\r\nend\r\n"
  edited = document.edit(&intent)
  C.equal(expected, edited.to_source)
  C.equal(expected, edited.edit(&intent).to_source)
end

C.test("absent intent preserves trailing comment and other declarations") do
  document = GAST.parse("group :test do\n  gem 'old' # rationale\n  gem 'new'\nend\n")
  intent = proc { group(:test) { without_gem "old" } }
  edited = document.edit(&intent)
  C.equal("group :test do\n  # rationale\n  gem 'new'\nend\n", edited.to_source)
  C.equal(edited.to_source, edited.edit(&intent).to_source)
end

C.test("unsupported and ambiguous edits are transactional") do
  source = "gem 'rack', VERSION\ngem 'dupe'\ngem 'dupe'\n"
  document = GAST.parse(source)
  C.raises(GAST::Ambiguous) { document.edit { gem "new"; gem "dupe" } }
  C.raises(GAST::Unsupported) { document.edit { gem "rack", "3" } }
  C.equal(source, document.to_source)
  C.raises(GAST::Unsupported) { GAST.parse("gem NAME\n").edit { gem "rack" } }
  C.raises(GAST::Unsupported) { GAST.parse("gem 'rack' if CI\n").edit { gem "rack" } }
  C.raises(GAST::Unsupported) { GAST.parse("group(:test) { gem 'rack' }").edit { group(:test) { gem "new" } } }
end

C.test("different scopes are independent; duplicate scopes are ambiguous") do
  document = GAST.parse("gem 'rack'\ngroup :test do\n  gem 'rack'\nend\n")
  C.equal("gem 'rack', \"3\"\ngroup :test do\n  gem 'rack'\nend\n", document.edit { gem "rack", "3" }.to_source)
  C.raises(GAST::Ambiguous) { GAST.parse("group :test do\nend\ngroup :test do\nend\n").edit { group(:test) { gem "x" } } }
end

C.test("multiline replacement preserves comments and refuses to remove them") do
  source = "gem 'rack',\n    '~> 2', # keep\n    '< 4'\n"
  document = GAST.parse(source)
  C.equal(source.sub("~> 2", "~> 3"), document.edit { gem "rack", "~> 3", "< 4" }.to_source)
  C.raises(GAST::Unsupported) { document.edit { gem "rack", requirements: [] } }
end

C.test("insertion respects __END__, no final newline and multibyte offsets") do
  source = "# café\ngem 'x', '1'\n__END__\nopaque"
  expected = "# café\ngem 'x', '2'\ngem \"y\"\n__END__\nopaque"
  C.equal(expected, GAST.parse(source).edit { gem "x", "2"; gem "y" }.to_source)
  C.equal("gem 'x'\ngem \"y\"\n", GAST.parse("gem 'x'").edit { gem "y" }.to_source)
end

C.test("never evaluate source; syntax errors fail") do
  C.equal("raise 'must not execute'\n", GAST.parse("raise 'must not execute'\n").to_source)
  C.raises(GAST::ParseError) { GAST.parse("gem (") }
end

C.test("same groups and platform aliases do not create duplicate scopes") do
  source = "group :test, :development do\n  platform :ruby do\n    gem 'rack'\n  end\nend\n"
  intent = proc { group(:development, :test) { platforms(:ruby) { gem "rack" } } }
  C.equal(source, GAST.parse(source).edit(&intent).to_source)
end

C.test("heredoc and dynamic requirements cannot be silently deleted or replaced") do
  document = GAST.parse("gem 'rack', <<~REQ\n  3\nREQ\n")
  C.raises(GAST::Unsupported) { document.edit { gem "rack", "4" } }
  C.raises(GAST::Unsupported) { document.edit { gem "rack", requirements: [] } }
  C.raises(GAST::Unsupported) { document.edit { without_gem "rack" } }
  C.raises(GAST::Unsupported) { GAST.parse("gem 'rack', VERSION\n").edit { gem "rack", requirements: [] } }
end

C.test("edit_file publishes only a successful changed candidate") do
  path = File.join(Dir.pwd, "gast-contract-tmp.Gemfile")
  begin
    File.binwrite(path, "gem 'rack', '2'\n")
    edited = GAST.edit_file(path) { gem "rack", "3" }
    C.equal("gem 'rack', '3'\n".b, File.binread(path))
    C.equal(edited.to_source, GAST.edit_file(path) { gem "rack", "3" }.to_source)
    C.raises(GAST::Unsupported) { GAST.edit_file(path) { gem "rack", "4"; gem "other", require: Object.new } }
    C.equal(edited.to_source, File.binread(path))
  ensure
    File.delete(path) if File.exist?(path)
  end
end

C.test("ruby literal and file forms reconcile without conflicting declarations") do
  file = GAST.parse("ruby file: '.ruby-version' # keep\n")
  literal = file.edit { ruby "4.0.10" }
  C.equal("ruby \"4.0.10\" # keep\n", literal.to_source)
  C.equal(literal.to_source, literal.edit { ruby "4.0.10" }.to_source)
  restored = literal.edit { ruby file: ".ruby-version" }
  C.equal("ruby file: \".ruby-version\" # keep\n", restored.to_source)
  C.equal(restored.to_source, restored.edit { ruby file: ".ruby-version" }.to_source)
  C.raises(ArgumentError) { file.edit { ruby "4.0.10", file: ".ruby-version" } }
  C.equal('ruby("4.0.10")', GAST.parse('ruby(file: ".ruby-version",)').edit { ruby "4.0.10" }.to_source)
  C.equal("ruby('4.0.10', engine: \"ruby\") # keep\n", GAST.parse("ruby('4.0.10', file: '.ruby-version', engine: \"ruby\") # keep\n").edit { ruby "4.0.10" }.to_source)
end

puts "#{C.count} tests, #{C.assertions} assertions"
