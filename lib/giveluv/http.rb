# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "uri"

module Giveluv
  # A small JSON-over-HTTPS client shared by both API wrappers. It sends a
  # bearer token, parses JSON, waits out rate limits, and turns failures into
  # Giveluv errors.
  class HTTP
    VERBS = { get: Net::HTTP::Get, post: Net::HTTP::Post, put: Net::HTTP::Put }.freeze
    RETRIABLE = [429, 500, 502, 503, 504].freeze
    AUTH_FAILURES = [401, 403].freeze
    NETWORK_ERRORS = [SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, EOFError].freeze
    DEFAULT_WAIT = 5
    MAX_WAIT = 120

    def initialize(service:, base_url:, token:, max_retries: 4, sleeper: Kernel.method(:sleep))
      @service = service
      @base = URI(base_url.end_with?("/") ? base_url : "#{base_url}/")
      @token = token
      @max_retries = max_retries
      @sleeper = sleeper
    end

    def get(path, params = {})
      uri = uri_for(path)
      uri.query = URI.encode_www_form(params) unless params.empty?
      perform(:get, uri)
    end

    def post(path, body) = perform(:post, uri_for(path), body)
    def put(path, body) = perform(:put, uri_for(path), body)

    private

    # Paths are relative to the base URL, so the base's own path is kept.
    def uri_for(path)
      URI.join(@base, path.delete_prefix("/"))
    end

    def perform(verb, uri, body = nil)
      response = with_retries { deliver(build_request(verb, uri, body)) }
      parsed = parse(response.body)
      return parsed if response.is_a?(Net::HTTPSuccess)

      raise error_class(response.code.to_i).new(service: @service, status: response.code.to_i, body: parsed)
    end

    def build_request(verb, uri, body)
      request = VERBS.fetch(verb).new(uri)
      request["Authorization"] = "Bearer #{@token}"
      request["Accept"] = "application/json"
      request["User-Agent"] = "giveluv/#{VERSION}"
      unless body.nil?
        request["Content-Type"] = "application/json"
        request.body = JSON.generate(body)
      end
      request
    end

    def deliver(request)
      uri = request.uri
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 15, read_timeout: 60) do |http|
        http.request(request)
      end
    rescue *NETWORK_ERRORS => e
      raise ConnectionError, "Could not reach #{@service} (#{uri.host}): #{e.message}"
    end

    # Runs the block, sleeping and trying again while the server is rate
    # limiting us or failing transiently. Returns the last response either way.
    def with_retries
      retries = 0
      loop do
        response = yield
        return response unless RETRIABLE.include?(response.code.to_i) && retries < @max_retries

        retries += 1
        @sleeper.call(wait_for(response, retries))
      end
    end

    # Honour Retry-After when the server sends one; otherwise back off.
    def wait_for(response, retries)
      seconds = Integer(response["Retry-After"], exception: false) || (DEFAULT_WAIT * retries)
      seconds.clamp(1, MAX_WAIT)
    end

    def parse(text)
      return nil if text.to_s.strip.empty?

      JSON.parse(text)
    rescue JSON::ParserError
      text
    end

    def error_class(status)
      return AuthenticationError if AUTH_FAILURES.include?(status)
      return RetriesExhaustedError if RETRIABLE.include?(status)

      APIError
    end
  end
end
