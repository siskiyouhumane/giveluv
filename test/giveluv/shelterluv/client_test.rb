# frozen_string_literal: true

require "test_helper"

module Giveluv
  module Shelterluv
    class ClientTest < Minitest::Test
      PEOPLE = "https://new.shelterluv.com/api/v1/people"

      def setup
        @client = Client.new(api_key: "sl-key")
      end

      def test_asks_for_adopters_with_the_bearer_token
        request = stub_people({ "limit" => "100", "offset" => "0" }, people: [record(1)], has_more: false)
                  .with(headers: { "Authorization" => "Bearer sl-key" })

        people = @client.adopters.to_a

        assert_requested request
        assert_equal [build_person(id: "1", email: "adopter1@example.com")], people
      end

      def test_follows_has_more_across_pages_using_offsets
        first = stub_people({ "offset" => "0" }, people: [record(1), record(2)], has_more: true)
        second = stub_people({ "offset" => "2" }, people: [record(3)], has_more: false)

        assert_equal %w[1 2 3], @client.adopters.map(&:id)
        assert_requested first
        assert_requested second
      end

      def test_since_is_sent_as_a_unix_timestamp
        since = Time.utc(2024, 11, 12, 12, 0, 0)
        request = stub_people({ "from" => since.to_i.to_s }, people: [], has_more: false)

        assert_empty @client.adopters(since: since).to_a
        assert_requested request
      end

      def test_without_since_no_from_parameter_is_sent
        stub_people({}, people: [], has_more: false)

        @client.adopters.to_a

        assert_requested(:get, PEOPLE, query: { "type" => "adopter", "limit" => "100", "offset" => "0" })
      end

      def test_stops_on_an_empty_page_even_if_has_more_is_set
        stub_people({ "offset" => "0" }, people: [], has_more: true)

        assert_empty @client.adopters.to_a
        assert_requested :get, PEOPLE, query: hash_including({}), times: 1
      end

      def test_accepts_a_bare_array_and_pages_while_pages_are_full
        full_page = Array.new(Client::PAGE_SIZE) { |index| record(index + 1) }
        stub_request(:get, PEOPLE).with(query: hash_including("offset" => "0"))
                                  .to_return(json_response(full_page))
        stub_request(:get, PEOPLE).with(query: hash_including("offset" => "100"))
                                  .to_return(json_response([record(101)]))

        assert_equal 101, @client.adopters.count
      end

      def test_is_lazy_until_enumerated
        stub_people({}, people: [], has_more: false)

        @client.adopters

        assert_not_requested :get, PEOPLE, query: hash_including({})
      end

      def test_a_failure_reported_in_the_body_raises
        stub_request(:get, PEOPLE).with(query: hash_including({}))
                                  .to_return(json_response({ "success" => 0, "error_message" => "Invalid API key" }))

        error = assert_raises(APIError) { @client.adopters.to_a }

        assert_includes error.message, "Invalid API key"
      end

      def test_a_custom_base_url_is_used
        request = stub_request(:get, "https://shelterluv.example.test/api/v1/people")
                  .with(query: hash_including({})).to_return(json_response({ "people" => [], "has_more" => false }))

        Client.new(api_key: "k", base_url: "https://shelterluv.example.test/api/v1").adopters.to_a

        assert_requested request
      end

      private

      def stub_people(query, people:, has_more:)
        stub_request(:get, PEOPLE)
          .with(query: hash_including({ "type" => "adopter" }.merge(query)))
          .to_return(json_response({ "success" => 1, "people" => people, "has_more" => has_more,
                                     "total_count" => people.size }))
      end

      def record(number)
        { "Internal-ID" => number.to_s, "Firstname" => "Pat", "Lastname" => "Adopter",
          "Email" => "adopter#{number}@example.com" }
      end
    end
  end
end
