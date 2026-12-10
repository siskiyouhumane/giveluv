# frozen_string_literal: true

require "test_helper"

module Giveluv
  # What giveluv sends to Givebutter, through the gem: the bodies carry
  # giveluv's rules, so they are checked on the wire.
  class GivebutterAPITest < Minitest::Test
    CONTACTS = "https://api.givebutter.com/v1/contacts"
    TRANSACTIONS = "https://api.givebutter.com/v1/transactions"

    def setup
      @api = GivebutterAPI.new(::Givebutter::Client.new(api_key: "gb-key"))
    end

    def test_lists_every_contact_as_giveluvs_contact_with_the_bearer_token
      stub_page(1, [record(1).merge("phones" => [{ "value" => "+15305550199" }]), record(2)], next_page: true)
      stub_page(2, [record(3)], next_page: false)

      contacts = @api.contacts.to_a

      assert_requested :get, CONTACTS, query: { "page" => "1", "per_page" => "100" },
                                       headers: { "Authorization" => "Bearer gb-key" }
      assert_equal %w[1 2 3], contacts.map(&:id)
      assert_instance_of Contact, contacts.first
      assert_equal ["+15305550199"], contacts.first.phones
      assert_equal ["contact1@example.com"], contacts.first.emails
    end

    def test_is_lazy_until_enumerated
      stub_page(1, [], next_page: false)

      @api.contacts

      assert_not_requested :get, CONTACTS, query: hash_including({})
    end

    def test_connects_from_the_config
      config = Config.new({ "givebutter_url" => "https://gb.example.test" }, env: { "GIVEBUTTER_API_KEY" => "k" })
      stub_request(:get, "https://gb.example.test/v1/contacts/7").to_return(json_response(record(7)))

      assert_equal "7", GivebutterAPI.connect(config).contact(7).id
    end

    def test_creates_a_subscribed_tagged_contact_from_name_and_email_only
      stub_request(:post, CONTACTS).to_return(json_response({ "data" => record(77) }))

      contact = @api.create_contact(build_person(id: "1503822"), tags: %w[giveluv Foster], emails: ["pat@work.test"])

      assert_equal "77", contact.id
      assert_requested :post, CONTACTS, body: {
        first_name: "Pat", last_name: "Adopter", primary_email: "pat@example.com", email_subscription: true,
        tags: %w[giveluv Foster], emails: [{ value: "pat@work.test", type: "personal" }]
      }
    end

    def test_a_person_without_an_email_is_created_from_name_and_tags_alone
      stub_request(:post, CONTACTS).to_return(json_response({ "data" => record(78) }))

      @api.create_contact(build_person(email: nil), tags: ["GT2026"])

      assert_requested :post, CONTACTS, body: { first_name: "Pat", last_name: "Adopter", tags: ["GT2026"] }
    end

    def test_a_rejected_contact_raises_the_gems_error_with_givebutters_message
      stub_request(:post, CONTACTS).to_return(json_response({ "message" => "The name is required." }, status: 422))

      error = assert_raises(::Givebutter::ValidationError) { @api.create_contact(build_person, tags: []) }

      assert_equal 422, error.status
      assert_includes error.message, "The name is required."
    end

    def test_adds_tags_through_the_additive_endpoint
      stub_request(:post, "#{CONTACTS}/42/tags/add").to_return(json_response(record(42)))

      assert_nil @api.add_tags(build_contact(id: "42"), %w[giveluv Foster])
      assert_requested :post, "#{CONTACTS}/42/tags/add", body: { tags: %w[giveluv Foster] }
    end

    def test_adds_the_phone_number_as_primary_with_the_contacts_own_name_and_texting_off_for_a_new_contact
      stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

      @api.set_phone(build_contact(id: "42", phones: ["+15305550199"]), "+15305550100", names: %w[Chris Donor],
                                                                                        texting_off: true)

      assert_requested :put, "#{CONTACTS}/42", body: {
        first_name: "Chris", last_name: "Donor", sms_opt_in: false, phones: [{ value: "+15305550100",
                                                                               is_primary: true }]
      }
    end

    def test_adds_a_phone_number_without_touching_texting_on_an_existing_contact
      stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))

      @api.set_phone(build_contact(id: "42"), "+15305550100", names: %w[Pat Adopter])

      assert_requested :put, "#{CONTACTS}/42", body: {
        first_name: "Pat", last_name: "Adopter", phones: [{ value: "+15305550100", is_primary: true }]
      }
    end

    def test_adds_the_address_as_primary_without_removing_the_old_or_mentioning_the_mail_subscription
      stub_request(:put, "#{CONTACTS}/42").to_return(json_response(record(42)))
      old = [build_givebutter_address(id: "7"), build_givebutter_address(id: nil, line1: "9 Elm St")]

      @api.set_address(build_contact(id: "42", addresses: old), build_address(unit: "Apt 4", state: nil),
                       names: %w[Pat Adopter], country: "US")

      assert_requested :put, "#{CONTACTS}/42", body: {
        first_name: "Pat", last_name: "Adopter",
        addresses: [{ address_1: "12 Main St", address_2: "Apt 4", city: "Yreka", state: nil, zipcode: "96097",
                      country: "US", is_primary: true }]
      }
    end

    def test_a_rejected_detail_raises
      stub_request(:put, "#{CONTACTS}/42").to_return(json_response({ "message" => "Invalid phone." }, status: 422))

      error = assert_raises(::Givebutter::APIError) { @api.set_phone(build_contact(id: "42"), "+1530", names: %w[P A]) }

      assert_includes error.message, "Invalid phone."
    end

    def test_lists_transactions_as_the_gems_records
      stub_request(:get, "#{TRANSACTIONS}?page=1&per_page=100")
        .to_return(json_response({ "data" => [{ "id" => 1, "internal_note" => "Mightycause #7" }],
                                   "links" => { "next" => "#{TRANSACTIONS}?page=2" } }))
      stub_request(:get, "#{TRANSACTIONS}?page=2&per_page=100")
        .to_return(json_response({ "data" => [{ "id" => 2 }], "links" => { "next" => nil } }))

      transactions = @api.transactions.to_a

      assert_equal [1, 2], transactions.map(&:id)
      assert_equal "Mightycause #7", transactions.first.internal_note
    end

    def test_records_a_gift_as_a_transaction_on_the_contact
      stub = stub_request(:post, TRANSACTIONS).to_return(json_response({ "data" => { "id" => 9 } }))
      gift = Gift.new(id: "24617235", amount: 25.0, at: Time.new(2026, 12, 1, 20, 0, 37, "-08:00"), payment: "card",
                      note: "General Fund")

      assert_nil @api.create_transaction(build_contact(id: "42"), gift, campaign: "YBLI3G")
      assert_requested stub, body: { contact_id: 42, campaign_code: "YBLI3G", amount: 25.0, method: "card",
                                     transacted_at: "2026-12-02T04:00:37Z",
                                     internal_note: "Mightycause #24617235: General Fund" }
    end

    def test_looks_contacts_up_by_a_list_of_emails
      stub_request(:get, CONTACTS).with(query: { "email" => "pat@example.com,sam@example.com", "page" => "1",
                                                 "per_page" => "100" })
                                  .to_return(json_response({ "data" => [record(1)], "links" => { "next" => nil } }))

      contacts = @api.contacts_with_emails(["pat@example.com", "sam@example.com"])

      assert_equal ["1"], contacts.map(&:id)
      assert_instance_of Contact, contacts.first
    end

    def test_reads_one_contacts_transactions_when_asked
      stub_request(:get, TRANSACTIONS).with(query: { "contacts" => "42", "page" => "1", "per_page" => "100" })
                                      .to_return(json_response({ "data" => [{ "id" => "t1" }],
                                                                 "links" => { "next" => nil } }))

      assert_equal ["t1"], @api.transactions(contact: build_contact(id: "42")).map(&:id)
    end

    def test_a_gift_carries_its_id_as_a_labelled_external_id_as_well_as_in_the_note
      stub = stub_request(:post, TRANSACTIONS).to_return(json_response({ "id" => 9 }))

      @api.create_transaction(build_contact(id: "42"), Gift.new(id: "77", amount: 5.0, at: Time.utc(2026)),
                              campaign: "C")

      assert_requested stub, body: hash_including("external_id" => "77", "external_label" => "Mightycause",
                                                  "internal_note" => "Mightycause #77")
    end

    def test_a_gift_is_labelled_with_the_source_it_came_from
      stub = stub_request(:post, TRANSACTIONS).to_return(json_response({ "id" => 9 }))
      gift = Gift.new(id: "SISK-T-138", source: Gifts::SHELTERLUV, amount: 26.03, at: Time.utc(2026, 11, 30, 8),
                      payment: "card", note: "Monthly Donors")

      @api.create_transaction(build_contact(id: "42"), gift, campaign: "C")

      assert_requested stub, body: hash_including("external_id" => "SISK-T-138", "external_label" => "Shelterluv",
                                                  "internal_note" => "Shelterluv #SISK-T-138: Monthly Donors")
    end

    def test_leaves_a_note_in_the_contacts_timeline
      stub = stub_request(:post, "#{CONTACTS}/42/activities").to_return(json_response({ "id" => 5 }))

      assert_nil @api.add_note(build_contact(id: "42"), "giveluv did a thing")
      assert_requested stub, body: { type: "note", subject: "giveluv", note: "giveluv did a thing" }
    end

    def test_a_logger_sees_the_requests
      log = StringIO.new
      config = Config.new({ "givebutter_url" => "https://gb.example.test" }, env: { "GIVEBUTTER_API_KEY" => "k" })
      stub_request(:get, "https://gb.example.test/v1/contacts/7").to_return(json_response(record(7)))

      GivebutterAPI.connect(config, logger: Logger.new(log, level: Logger::DEBUG)).contact(7)

      assert_includes log.string, "GET /v1/contacts/7 200"
    end

    def test_a_missing_contact_raises_not_found
      stub_request(:get, "#{CONTACTS}/9").to_return(json_response({ "message" => "No query results" }, status: 404))

      assert_raises(::Givebutter::NotFoundError) { @api.contact(9) }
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
