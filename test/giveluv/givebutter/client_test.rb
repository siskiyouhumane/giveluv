# frozen_string_literal: true

require "test_helper"

module Giveluv
  module Givebutter
    class ClientTest < Minitest::Test
      CONTACTS = "https://api.givebutter.com/v1/contacts"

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

        contact = @client.create_contact(build_person(id: "1503822"), tags: ["giveluv"], subscribed: true)

        assert_equal "77", contact.id
        assert_requested :post, CONTACTS, headers: { "Authorization" => "Bearer gb-key" }, body: {
          first_name: "Pat", last_name: "Adopter", primary_email: "pat@example.com",
          email_subscription: true, tags: ["giveluv"]
        }
      end

      def test_creates_an_unsubscribed_contact
        stub_request(:post, CONTACTS).to_return(json_response(record(78)))

        @client.create_contact(build_person, tags: ["giveluv"], subscribed: false)

        assert_requested :post, CONTACTS, body: hash_including("email_subscription" => false, "tags" => ["giveluv"])
      end

      def test_reads_a_created_contact_wrapped_in_a_data_envelope
        stub_request(:post, CONTACTS).to_return(json_response({ "data" => record(79) }))

        contact = @client.create_contact(build_person, tags: [], subscribed: true)

        assert_equal "79", contact.id
      end

      def test_a_rejected_contact_raises_with_givebutters_message
        stub_request(:post, CONTACTS).to_return(json_response({ "message" => "The name is required." }, status: 422))

        error = assert_raises(APIError) { @client.create_contact(build_person, tags: [], subscribed: true) }

        assert_equal 422, error.status
        assert_includes error.message, "The name is required."
      end

      def test_sets_a_phone_number_with_texting_switched_off
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

        @client.add_phone(build_contact(id: "42"), build_person(first_name: "Sam", phone: "+15305550100"))

        assert_requested :put, "#{CONTACTS}/42", body: {
          first_name: "Sam", last_name: "Adopter", sms_opt_in: false,
          phones: [{ value: "+15305550100", is_primary: true }]
        }
      end

      def test_sets_an_address_without_mentioning_the_mail_subscription
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))
        person = build_person(address: build_address(unit: "Apt 4"))

        @client.add_address(build_contact(id: "42"), person, country: "US")

        assert_requested :put, "#{CONTACTS}/42", body: {
          first_name: "Pat", last_name: "Adopter",
          addresses: [{ address_1: "12 Main St", address_2: "Apt 4", city: "Yreka", state: "CA",
                        zipcode: "96097", country: "US", is_primary: true }]
        }
      end

      def test_sets_an_address_and_turns_mail_off_for_a_new_unsubscribed_contact
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))
        person = build_person(address: build_address)

        @client.add_address(build_contact(id: "42"), person, country: "US", unsubscribe_mail: true)

        assert_requested(:put, "#{CONTACTS}/42") do |request|
          body = JSON.parse(request.body)
          body["address_subscription"] == false && body.dig("addresses", 0, "address_2").nil? &&
            body.dig("addresses", 0, "zipcode") == "96097"
        end
      end

      def test_a_rejected_phone_number_raises
        stub_request(:put, "#{CONTACTS}/42").to_return(json_response({ "message" => "Invalid phone." }, status: 422))

        error = assert_raises(APIError) do
          @client.add_phone(build_contact(id: "42"), build_person(phone: "+15305550100"))
        end

        assert_includes error.message, "Invalid phone."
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
