# Contributing

Issues and pull requests are welcome.

- `lib/indrava/operations.rb` is generated: do not edit it by hand. Edit `scripts/generate.rb` or `openapi.json`, then run `ruby scripts/generate.rb`.
- Run the tests before opening a pull request: `bundle exec rake test`. Tests stub the transport and never call the real API.
- Keep the change small and say why it is needed.
