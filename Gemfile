# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# The API gems live alongside giveluv while they are developed together.
gem "givebutter", path: "../givebutter"
gem "shelterluv", path: "../shelterluv"

group :development, :test do
  gem "minitest", "~> 5.20"
  gem "rake", "~> 13.0"
  gem "rubocop", "~> 1.72", require: false
  gem "rubocop-minitest", "~> 0.37", require: false
  gem "rubocop-rake", "~> 0.7", require: false
  gem "webmock", "~> 3.20"
end
