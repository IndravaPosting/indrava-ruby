# frozen_string_literal: true

require_relative "lib/indrava/version"

Gem::Specification.new do |spec|
  spec.name = "indrava"
  spec.version = Indrava::VERSION
  spec.authors = ["Indrava"]
  spec.summary = "Ruby client for the Indrava social media scheduling API."
  spec.description = "One method per operation of the Indrava public API: schedule and publish posts, manage channels, media, approvals, inbox and analytics. net/http only."
  spec.homepage = "https://indrava.net"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1"
  spec.metadata = {
    "source_code_uri" => "https://github.com/IndravaPosting/indrava-ruby",
    "documentation_uri" => "https://indrava.forumulate.com",
    "changelog_uri" => "https://github.com/IndravaPosting/indrava-ruby/blob/main/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }
  spec.files = Dir["lib/**/*.rb"] + %w[README.md LICENSE CHANGELOG.md]
  spec.require_paths = ["lib"]
end
