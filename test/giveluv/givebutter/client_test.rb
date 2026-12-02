# frozen_string_literal: true

require "test_helper"

module Giveluv
  module Givebutter
    class ClientTest < Minitest::Test
      CONTACTS = "https://api.givebutter.com/v1/contacts"
      TRANSACTIONS = "https://api.givebutter.com/v1/transactions"

      def setup
        @client = Client.new(api_key: "gb-key")
      end

      def test_lists_contacts_with_the_bearer_token_at_the_largest_page_size
        request = stub_page(1, [record(1)], next_page: false).with(headers: { "Authorization" => "Bearer gb-key" })

        contacts = @client.contacts.to_a

        assert_requested request
        assert_equal ["1"], contacts.map(&:id)
        assert_equal ["contact1@example.com"], contacts.first.emails
      end

      def test_reads_a_contacts_phones_and_addresses_as_the_api_sends_them
        record = record(1).merge("type" => "individual", "primary_phone" => "+15305550199",
                                 "phones" => [{ "type" => "home", "value" => "+15305550199" }],
                                 "addresses" => [{ "address_1" => "19 Ordway Rd", "address_2" => nil, "city" => "Weed",
                                                   "state" => "CA", "zipcode" => "96094", "country" => "USA",
                                                   "type" => "home", "is_primary" => true }])
        stub_page(1, [record], next_page: false)

        contact = @client.contacts.first

        assert_equal ["+15305550199"], contact.phones
        assert_equal [build_givebutter_address(line1: "19 Ordway Rd", city: "Weed", zip: "96094")], contact.addresses
        refute_predicate contact, :company?
      end

      def test_follows_pages_until_there_is_no_next_link
        stub_page(1, [record(1), record(2)], next_page: true)
        stub_page(2, [record(3)], next_page: true)
        stub_page(3, [record(4)], next_page: false)

        assert_equal %w[1 2 3 4], @client.contacts.map(&:id)
        assert_not_requested :get, CONTACTS, query: hash_including("page" => "4")
      end

      def test_stops_on_an_empty_page_even_with_a_next_link
        stub_page(1, [], next_page: true)

        assert_empty @client.contacts.to_a
        assert_requested :get, CONTACTS, query: hash_including({}), times: 1
      end

      def test_is_lazy_until_enumerated
        stub_page(1, [], next_page: false)

        @client.contacts

        assert_not_requested :get, CONTACTS, query: hash_including({})
      end

      def test_creates_a_subscribed_tagged_contact_from_name_and_email_only
        stub_request(:post, CONTACTS).to_return(json_response(record(77)))

        contact = @client.create_contact(build_person(id: "1503822"), tags: %w[giveluv Foster])

        assert_equal "77", contact.id
        assert_requested :post, CONTACTS, headers: { "Authorization" => "Bearer gb-key" }, body: {
          first_name: "Pat", last_name: "Adopter", primary_email: "pat@example.com",
          email_subscription: true, tags: %w[giveluv Foster]
        }
      end

      def test_reads_a_created_contact_wrapped_in_a_data_envelope
        stub_request(:post, CONTACTS).to_return(json_response({ "data" => record(79) }))

        contact = @client.create_contact(build_person, tags: [])

        assert_equal "79", contact.id
      end

      def test_a_rejected_contact_raises_with_givebutters_message
        stub_request(:post, CONTACTS).to_return(json_response({ "message" => "The name is required." }, status: 422))

        error = assert_raises(APIError) { @client.create_contact(build_person, tags: []) }

        assert_equal 422, error.status
        assert_includes error.message, "The name is required."
      end

      def test_creates_a_contact_with_its_secondary_emails
        stub_request(:post, CONTACTS).to_return(json_response(record(77)))

        @client.create_contact(build_person, tags: ["giveluv"], emails: ["pat@work.test"])

        assert_requested :post, CONTACTS, body: hash_including("primary_email" => "pat@example.com",
                                                               "emails" => [{ "value" => "pat@work.test",
                                                                              "type" => "personal" }])
      end

      def test_adds_tags_through_the_additive_endpoint
        stub_request(:post, "#{CONTACTS}/42/tags/add").to_return(json_response(record(42)))

        @client.add_tags(build_contact(id: "42"), %w[giveluv Foster])

        assert_requested :post, "#{CONTACTS}/42/tags/add", body: { tags: %w[giveluv Foster] }
      end

      def test_sets_the_phone_number_as_primary_with_texting_switched_off
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

        @client.set_phone(build_contact(id: "42"), "+15305550100", names: %w[Sam Adopter], texting_off: true)

        assert_requested :put, "#{CONTACTS}/42", body: {
          first_name: "Sam", last_name: "Adopter", sms_opt_in: false,
          phones: [{ value: "+15305550100", is_primary: true }]
        }
      end

      def test_the_contacts_own_name_rides_along_not_the_persons
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

        @client.set_phone(build_contact(id: "42"), "+15305550100", names: %w[Chris Donor])

        assert_requested :put, "#{CONTACTS}/42", body: hash_including("first_name" => "Chris", "last_name" => "Donor")
      end

      def test_sets_the_address_as_primary_without_mentioning_the_mail_subscription
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

        @client.set_address(build_contact(id: "42"), build_address(unit: "Apt 4"), names: %w[Pat Adopter],
                                                                                   country: "US")

        assert_requested :put, "#{CONTACTS}/42", body: {
          first_name: "Pat", last_name: "Adopter",
          addresses: [{ address_1: "12 Main St", address_2: "Apt 4", city: "Yreka", state: "CA",
                        zipcode: "96097", country: "US", is_primary: true }]
        }
      end

      def test_sets_a_phone_number_without_touching_texting_on_an_existing_contact
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

        @client.set_phone(build_contact(id: "42"), "+15305550100", names: %w[Pat Adopter])

        assert_requested :put, "#{CONTACTS}/42", body: {
          first_name: "Pat", last_name: "Adopter", phones: [{ value: "+15305550100", is_primary: true }]
        }
      end

      def test_adds_a_partial_address_as_it_is
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

        @client.set_address(build_contact(id: "42"), build_address(state: nil, zip: nil), names: %w[Pat Adopter],
                                                                                          country: "US")

        assert_requested(:put, "#{CONTACTS}/42") do |request|
          address = JSON.parse(request.body).dig("addresses", 0)
          address.values_at("address_1", "city", "state", "zipcode") == ["12 Main St", "Yreka", nil, nil]
        end
      end

      def test_lists_transactions_page_by_page
        stub_request(:get, "#{TRANSACTIONS}?page=1&per_page=100")
          .to_return(json_response({ "data" => [{ "id" => 1, "internal_note" => "Mightycause #7" }],
                                     "links" => { "next" => "#{TRANSACTIONS}?page=2" } }))
        stub_request(:get, "#{TRANSACTIONS}?page=2&per_page=100")
          .to_return(json_response({ "data" => [{ "id" => 2 }], "links" => { "next" => nil } }))

        assert_equal([1, 2], @client.transactions.map { |t| t["id"] })
      end

      def test_records_a_gift_as_a_transaction_on_the_contact
        stub = stub_request(:post, TRANSACTIONS).to_return(json_response({ "data" => { "id" => 9 } }))
        gift = Gift.new(id: "24617235", amount: 25.0, at: Time.new(2026, 12, 1, 20, 0, 37, "-08:00"), payment: "card",
                        note: "General Fund")

        @client.create_transaction(build_contact(id: "42"), gift, campaign: "YBLI3G")

        assert_requested stub, body: { contact_id: 42, campaign_code: "YBLI3G", amount: 25.0, method: "card",
                                       transacted_at: "2026-12-02T04:00:37Z",
                                       internal_note: "Mightycause #24617235: General Fund" }
      end

      def test_replacing_a_phone_number_removes_the_old_ones_in_the_same_request
        stub = stub_request(:put, "#{CONTACTS}/42").to_return(json_response({}))

        @client.set_phone(build_contact(id: "42", phones: ["+15305550199", "530-555-0198"]), "+15305550100",
                          names: %w[Pat Adopter], replace: true)

        assert_requested stub, body: { first_name: "Pat", last_name: "Adopter",
                                       phones: [{ value: "+15305550100", is_primary: true }],
                                       remove_phones: ["+15305550199", "530-555-0198"] }
      end

      def test_replacing_an_address_removes_the_old_ones_by_id
        stub = stub_request(:put, "#{CONTACTS}/42").to_return(json_response({}))
        old = [build_givebutter_address(id: "7"), build_givebutter_address(id: nil, line1: "9 Elm St")]

        @client.set_address(build_contact(id: "42", addresses: old), build_address, names: %w[Pat Adopter],
                                                                                    country: "US", replace: true)

        assert_requested stub, body: { first_name: "Pat", last_name: "Adopter",
                                       addresses: [{ address_1: "12 Main St", address_2: nil, city: "Yreka",
                                                     state: "CA", zipcode: "96097", country: "US",
                                                     is_primary: true }],
                                       remove_address_ids: [7] }
      end

      def test_replace_sends_nothing_to_remove_when_the_contact_has_nothing
        stub = stub_request(:put, "#{CONTACTS}/42").to_return(json_response({}))

        @client.set_phone(build_contact(id: "42"), "+15305550100", names: %w[Pat Adopter], replace: true)

        assert_requested stub, body: { first_name: "Pat", last_name: "Adopter",
                                       phones: [{ value: "+15305550100", is_primary: true }] }
      end

      def test_a_rejected_phone_number_raises
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response({ "message" => "Invalid phone." }, status: 422))

        error = assert_raises(APIError) { @client.set_phone(build_contact(id: "42"), "+15305550100", names: %w[P A]) }

        assert_includes error.message, "Invalid phone."
      end

      def test_rejected_tags_raise
        stub_request(:post, "#{CONTACTS}/42/tags/add")
          .to_return(json_response({ "message" => "The tags field is required." }, status: 422))

        error = assert_raises(APIError) { @client.add_tags(build_contact(id: "42"), ["giveluv"]) }

        assert_includes error.message, "The tags field is required."
      end

      private

      def stub_page(number, records, next_page:)
        links = { "next" => next_page ? "#{CONTACTS}?page=#{number + 1}" : nil }
        stub_request(:get, CONTACTS)
          .with(query: { "page" => number.to_s, "per_page" => "100" })
          .to_return(json_response({ "data" => records, "links" => links, "meta" => { "current_page" => number } }))
      end

      def record(number)
        { "id" => number, "first_name" => "Pat", "last_name" => "Adopter",
          "primary_email" => "contact#{number}@example.com", "emails" => [], "tags" => [],
          "is_email_subscribed" => true }
      end
    end
  end
end
