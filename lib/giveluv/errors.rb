# frozen_string_literal: true

module Giveluv
  # Base class for every error giveluv raises on purpose.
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

  # The request never got an answer: DNS, TLS, a timeout, a dropped socket.
  class ConnectionError < Error; end

  # A remote API answered with something other than success.
  class APIError < Error
    attr_reader :service, :status, :body

    def initialize(service:, status:, body: nil)
      @service = service
      @status = status
      @body = body
      super(["#{service} responded with HTTP #{status}", detail].compact.join(": "))
    end

    private

    def detail
      text = body.is_a?(Hash) ? (body["message"] || body["error_message"] || body["error"]) : body
      text = text.to_s.strip
      text.empty? ? nil : text[0, 200]
    end
  end

  # The API key was rejected. Nothing else will work, so a sync aborts on this.
  class AuthenticationError < APIError; end

  # The API kept refusing or failing after every retry.
  class RetriesExhaustedError < APIError; end
end
