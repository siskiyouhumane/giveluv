# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "giveluv"

require "csv"
require "minitest/autorun"
require "stringio"
require "webmock/minitest"

require_relative "support/builders"
require_relative "support/fakes"
require_relative "support/xlsx"

WebMock.disable_net_connect!

module Minitest
  class Test
    include Giveluv::TestSupport::Builders
  end
end
