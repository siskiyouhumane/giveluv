# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ShelterluvAPITest < Minitest::Test
    PEOPLE = "https://new.shelterluv.com/api/v1/people"

    def setup
      @api = ShelterluvAPI.new(::Shelterluv::Client.new(api_key: "sl-key"))
    end

    def test_people_asks_for_everyone_and_answers_giveluvs_people
      record = record(1).merge("Attributes" => [{ "Internal-ID" => "7", "AttributeName" => "Foster" }])
      stub_people({ "limit" => "100", "offset" => "0" }, people: [record], has_more: false)
        .with(headers: { "Authorization" => "Bearer sl-key" })

      people = @api.people.to_a

      assert_equal [build_person(id: "1", email: "adopter1@example.com", attributes: ["Foster"])], people
      assert_not_requested :get, PEOPLE, query: hash_including("type" => "adopter")
    end

    def test_adopters_asks_for_the_adopter_type_with_since_as_a_unix_timestamp
      since = Time.utc(2024, 11, 12, 12, 0, 0)
      request = stub_people({ "type" => "adopter", "from" => since.to_i.to_s }, people: [], has_more: false)

      assert_empty @api.adopters(since: since).to_a
      assert_requested request
    end

    def test_people_since_is_sent_as_from_without_a_type
      since = Time.utc(2024, 11, 12, 12, 0, 0)
      stub_people({ "from" => since.to_i.to_s }, people: [record(1)], has_more: false)

      assert_equal ["1"], @api.people(since: since).map(&:id)
      assert_requested :get, PEOPLE, query: { "from" => since.to_i.to_s, "limit" => "100", "offset" => "0" }
    end

    def test_follows_has_more_across_pages
      stub_people({ "offset" => "0" }, people: [record(1), record(2)], has_more: true)
      stub_people({ "offset" => "100" }, people: [record(3)], has_more: false)

      assert_equal %w[1 2 3], @api.people.map(&:id)
    end

    def test_is_lazy_until_enumerated
      stub_people({}, people: [], has_more: false)

      @api.adopters

      assert_not_requested :get, PEOPLE, query: hash_including({})
    end

    def test_a_403_names_the_missing_people_scope
      stub_request(:get, PEOPLE).with(query: hash_including({})).to_return(json_response([], status: 403))

      error = assert_raises(::Shelterluv::AuthorizationError) { @api.people.to_a }

      assert_includes error.message, "HTTP 403: the API key has no People scope"
    end

    def test_connects_from_the_config
      config = Config.new({ "shelterluv_url" => "https://sl.example.test" }, env: { "SHELTERLUV_API_KEY" => "k" })
      stub_request(:get, "https://sl.example.test/api/v1/people").with(query: hash_including({}))
                                                                 .to_return(json_response({ "people" => [],
                                                                                            "has_more" => false }))

      assert_empty ShelterluvAPI.connect(config).people.to_a
    end

    private

    def stub_people(query, people:, has_more:)
      stub_request(:get, PEOPLE).with(query: hash_including(query))
                                .to_return(json_response({ "success" => 1, "people" => people, "has_more" => has_more,
                                                           "total_count" => people.size }))
    end

    def record(number)
      { "Internal-ID" => number.to_s, "Firstname" => "Pat", "Lastname" => "Adopter",
        "Email" => "adopter#{number}@example.com" }
    end
  end
end
