# frozen_string_literal: true

require "test_helper"

module Giveluv
  class HTTPTest < Minitest::Test
    BASE = "https://api.example.test/v1"

    def setup
      @sleeps = []
      @http = HTTP.new(service: "Example", base_url: BASE, token: "s3cret", max_retries: 2,
                       sleeper: ->(seconds) { @sleeps << seconds })
    end

    def test_get_sends_the_token_and_returns_parsed_json
      request = stub_request(:get, "#{BASE}/things")
                .with(headers: { "Authorization" => "Bearer s3cret", "Accept" => "application/json",
                                 "User-Agent" => "giveluv/#{VERSION}" })
                .to_return(json_response({ "ok" => true }))

      assert_equal({ "ok" => true }, @http.get("things"))
      assert_requested request
    end

    def test_get_encodes_query_parameters
      request = stub_request(:get, "#{BASE}/things").with(query: { "page" => "2", "q" => "a b" })
                                                    .to_return(json_response([]))

      @http.get("things", page: 2, q: "a b")

      assert_requested request
    end

    def test_paths_are_joined_onto_the_base_path_with_or_without_slashes
      stub_request(:get, "#{BASE}/things/7").to_return(json_response({}))

      HTTP.new(service: "Example", base_url: "#{BASE}/", token: "t").get("/things/7")
      @http.get("things/7")

      assert_requested :get, "#{BASE}/things/7", times: 2
    end

    def test_post_and_put_send_json_bodies
      stub_request(:post, "#{BASE}/things").to_return(json_response({ "id" => 1 }))
      stub_request(:put, "#{BASE}/things/1").to_return(json_response({ "id" => 1 }))

      @http.post("things", { name: "Pat" })
      @http.put("things/1", { name: "Sam" })

      json = { "Content-Type" => "application/json" }

      assert_requested :post, "#{BASE}/things", body: '{"name":"Pat"}', headers: json
      assert_requested :put, "#{BASE}/things/1", body: '{"name":"Sam"}', headers: json
    end

    def test_an_empty_success_body_is_nil
      stub_request(:post, "#{BASE}/things").to_return(status: 204, body: "")

      assert_nil @http.post("things", {})
    end

    def test_waits_for_retry_after_when_rate_limited_then_succeeds
      stub_request(:get, "#{BASE}/things")
        .to_return({ status: 429, headers: { "Retry-After" => "7" } }, json_response({ "ok" => true }))

      assert_equal({ "ok" => true }, @http.get("things"))
      assert_equal [7], @sleeps
    end

    def test_backs_off_further_each_time_without_retry_after
      stub_request(:get, "#{BASE}/things").to_return({ status: 503 }, { status: 502 }, json_response({}))

      @http.get("things")

      assert_equal [5, 10], @sleeps
    end

    def test_never_sleeps_longer_than_the_cap
      stub_request(:get, "#{BASE}/things")
        .to_return({ status: 429, headers: { "Retry-After" => "86400" } }, json_response({}))

      @http.get("things")

      assert_equal [HTTP::MAX_WAIT], @sleeps
    end

    def test_gives_up_after_the_retry_limit
      stub_request(:get, "#{BASE}/things").to_return(status: 429, headers: { "Retry-After" => "1" })

      error = assert_raises(RetriesExhaustedError) { @http.get("things") }

      assert_equal 429, error.status
      assert_equal [1, 1], @sleeps
      assert_requested :get, "#{BASE}/things", times: 3
    end

    def test_a_rejected_key_is_an_authentication_error_and_is_not_retried
      stub_request(:get, "#{BASE}/things").to_return(json_response({ "message" => "Unauthenticated." }, status: 401))

      error = assert_raises(AuthenticationError) { @http.get("things") }

      assert_equal "Example responded with HTTP 401: Unauthenticated.", error.message
      assert_empty @sleeps
    end

    def test_a_validation_failure_is_an_api_error_carrying_the_response
      body = { "message" => "The primary email is invalid.", "errors" => { "primary_email" => ["invalid"] } }
      stub_request(:post, "#{BASE}/things").to_return(json_response(body, status: 422))

      error = assert_raises(APIError) { @http.post("things", {}) }

      assert_instance_of APIError, error
      assert_equal 422, error.status
      assert_equal "Example", error.service
      assert_equal body, error.body
      assert_includes error.message, "The primary email is invalid."
    end

    def test_an_error_with_a_non_json_body_still_reports_the_status
      stub_request(:get, "#{BASE}/things").to_return(status: 404, body: "<html>Not Found</html>")

      error = assert_raises(APIError) { @http.get("things") }

      assert_includes error.message, "HTTP 404"
    end

    def test_error_messages_never_contain_the_token
      stub_request(:get, "#{BASE}/things").to_return(status: 401, body: "")

      error = assert_raises(AuthenticationError) { @http.get("things") }

      refute_includes error.message, "s3cret"
    end

    def test_a_timeout_is_a_connection_error_naming_the_service
      stub_request(:get, "#{BASE}/things").to_timeout

      error = assert_raises(ConnectionError) { @http.get("things") }

      assert_includes error.message, "Example"
      assert_includes error.message, "api.example.test"
    end

    def test_a_refused_connection_is_a_connection_error
      stub_request(:get, "#{BASE}/things").to_raise(Errno::ECONNREFUSED)

      assert_raises(ConnectionError) { @http.get("things") }
    end
  end
end
