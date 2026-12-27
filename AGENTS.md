# GAST engineering contract

GAST statically parses Gemfiles with Prism. Bundler and Ruby remain authoritative
for evaluation. Never execute a Gemfile to discover or edit dependency intent.

- Byte-identical unmodified round trips; no whole-file pretty-printing.
- Public construction and editing share one declarative vocabulary.
- Existing unspecified arguments and options stay untouched.
- Repeated application of the same supported intent must be idempotent.
- Ambiguous or unsupported edits fail rather than guess.
- Keep generic AST/source mechanics independent of dependency-specific policies.
- Preserve opaque Ruby and trivia; resolve scoped intent only in explicit static scopes.
- Add regression tests for every new syntax or editing behavior.
- GitLab CI only; run `bundle exec rake` and `gem build gast.gemspec`.
