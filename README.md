# GAST

Lossless Gemfile source tooling for Ruby, powered by Prism. Declare the
dependency intent; GAST reconciles the source. Ruby and Bundler remain the
evaluators.

## Use

```ruby
require "gast"

document = GAST.parse_file("Gemfile")
edited = document.edit do
  source "https://rubygems.org"
  ruby "3.4.0"

  gem "rails", "~> 8.0"
  gem "prism", require: false
  gem "my_library", git: "https://github.com/example/my_library.git", branch: "main"

  group :development, :test do
    gem "rspec", "~> 3.0"
    gem "rubocop", require: false
    without_gem "obsolete_tool"
  end
end

edited.write("Gemfile")
```

There is no search, remove-and-append, or string rewriting logic in the caller.
The same vocabulary constructs a new Gemfile instead:

```ruby
GAST.build do
  source "https://rubygems.org"
  gemspec

  group :test do
    gem "rspec"
  end
end.write("Gemfile")
```

Use `GAST.edit_file("Gemfile") { gem "rack" }` to apply intent directly to a
file. Writes occur only after successful parsing and only when bytes change.

Blocks also accept an explicit editor argument, e.g.
`document.edit { |f| f.gem "rack" }`.

### Intent semantics

- A declared gem is present in the **selected lexical scope**. Zero matching
  declarations inserts one, one reconciles it, multiple raises `GAST::Ambiguous`.
- Omitted version constraints and options remain as they are. Positional
  version strings declare the desired constraints; `requirements: []` removes
  all existing constraints. Named options merge into existing options. Options
  not declared by the caller are untouched.
- `without_gem "rack"` makes that declaration absent in the selected scope.
- `ruby`, `gemspec`, and non-block `source` reconcile a unique declaration
  in the selected scope. A block `source`, `group`, `platforms` (or
  `platform`), `git`, or `path` selects or creates a nested scope.
  Group and platform identities are sets of names, not argument order.
  `ruby "4.0"` and `ruby file: ".ruby-version"` are mutually exclusive
  intent forms; declaring one replaces the other.
- A scope is not an evaluated Bundler dependency group. Root-level
  `group:`/ `platforms:` options are not moved into blocks; nested
  declarations and root declarations are independent. Neither dynamic
  branches nor included Gemfiles are evaluated.
- Both building and editing use the same editor. Reapplying supported intent is
  byte-idempotent. Documents are snapshots; an unsuccessful edit leaves the
  original untouched. File writes are explicit.

## Reading

```ruby
document = GAST.parse_file("Gemfile")
document.to_source # exact original bytes
document.nodes     # typed calls, scopes and opaque Ruby nodes
document.gems.each do |dependency|
  p [dependency.name, dependency.requirements, dependency.to_source]
end
```

Prism owns parsing, including comments and byte offsets. GAST does not evaluate
Ruby, resolve dependencies, or regenerate untouched source. `gems` traverses
recognized lexical scopes, not evaluated branches. Dynamic values are exposed
as `GAST::Literal::DYNAMIC`; each node also exposes its Prism `syntax`.

## Preservation contract and initial boundaries

Unmodified documents preserve every byte, including CRLF, comments, whitespace,
and arbitrary valid Ruby. Mutations use surgical byte-range changes and reparse
the whole candidate before returning it. Existing string quote style is retained
when the replacement can be represented safely in that style. Insertions use
the surrounding newline and indentation where available.

Unsupported edits fail instead of guessing: dynamic names/constraints when
targeted, ambiguous declarations, potentially matching declarations in opaque
control flow, option splats, nonliteral scope identities, edits removing
internal comments or heredocs, and insertions into single-line/brace blocks.
Syntax errors raise `GAST::ParseError`. GAST does not assert the result is a
valid **evaluated** Bundler configuration (for example, two separate scopes
may impose incompatible constraints). No lockfile changes or dependency
resolution are performed.

## Development

Ruby 3.2+, Bundler, and Prism 1.7–2.x.

```sh
bundle install
bundle exec rake
gem build gast.gemspec
```

The dependency-free executable contract suite also runs with
`ruby -Ilib test/gast_test.rb`, including on Ruby WASM where Prism is available.
GitLab CI only.
