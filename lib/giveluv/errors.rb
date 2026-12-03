# frozen_string_literal: true

module Giveluv
  # Base class for every error giveluv raises on purpose. The API gems raise
  # their own: Givebutter::Error and Shelterluv::Error.
  class Error < StandardError; end

  # A config file is missing, unreadable, or lacks a required setting.
  class ConfigError < Error; end

  # An exported file is missing, unreadable, or lacks a needed column.
  class ExportError < Error; end

  # An incremental sync was requested before any sync has succeeded.
  class NoPreviousSyncError < Error
    def initialize(message = "No previous sync on record. Run `giveluv full` first.")
      super
    end
  end

  # The API errors after which nothing else in a run would succeed: a
  # refused key, a key without the needed scope, rate limiting or server
  # trouble that outlasted every retry. A run stops on these rather than
  # failing one person at a time.
  FATAL_API_ERRORS = [
    Givebutter::AuthenticationError, Givebutter::AuthorizationError, Givebutter::RateLimitError,
    Givebutter::ServerError, Shelterluv::AuthenticationError, Shelterluv::AuthorizationError,
    Shelterluv::RateLimitError, Shelterluv::ServerError
  ].freeze

  # Every error either API gem raises, for the command line to report.
  API_ERRORS = [Givebutter::Error, Shelterluv::Error].freeze
end
