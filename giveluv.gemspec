# frozen_string_literal: true

require_relative "lib/giveluv/version"

Gem::Specification.new do |spec|
  spec.name = "giveluv"
  spec.version = Giveluv::VERSION
  spec.authors = ["Siskiyou Humane Society"]

  spec.summary = "Sync Shelterluv adopters into Givebutter contacts."
  spec.description = <<~DESCRIPTION
    giveluv copies adopters from Shelterluv into Givebutter as contacts. It
    dedupes on email against every existing Givebutter contact, honours a
    hand-edited exclusion list, and creates adopters older than a configurable
    cutoff as unsubscribed, tagged contacts so they stay out of appeals.
  DESCRIPTION
  spec.homepage = "https://github.com/siskiyouhumane/giveluv"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "exe/*", "LICENSE", "README.md", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["giveluv"]
  spec.require_paths = ["lib"]

  spec.add_dependency "csv", "~> 3.2"
  spec.add_dependency "givebutter", "~> 0.1"
  spec.add_dependency "logger", "~> 1.6"
  spec.add_dependency "rexml", "~> 3.3"
  spec.add_dependency "rubyzip", "~> 3.0"
  spec.add_dependency "shelterluv", "~> 0.1"
  spec.add_dependency "sqlite3", "~> 2.0"
  spec.add_dependency "thor", "~> 1.3"
end
