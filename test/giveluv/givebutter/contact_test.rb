# frozen_string_literal: true

require "test_helper"

module Giveluv
  module Givebutter
    class ContactTest < Minitest::Test
      def test_builds_from_an_api_record
        contact = Contact.from_api(
          "id" => 4821, "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => "Pat@Example.com",
          "emails" => [{ "type" => "home", "value" => "pat@example.com" },
                       { "type" => "work", "value" => "PAT@work.test" }],
          "tags" => %w[Donor giveluv-inactive], "is_email_subscribed" => false
        )

        assert_equal "4821", contact.id
        assert_equal "Pat", contact.first_name
        assert_equal "Adopter", contact.last_name
        assert_equal ["pat@example.com", "pat@work.test"], contact.emails
        assert_equal %w[Donor giveluv-inactive], contact.tags
        refute_predicate contact, :subscribed?
      end

      def test_emails_are_collected_from_every_shape_the_api_uses
        assert_equal ["a@example.com"], Contact.from_api("primary_email" => "a@example.com").emails
        assert_equal ["a@example.com", "b@example.com"],
                     Contact.from_api("primary_email" => "a@example.com", "emails" => ["b@example.com"]).emails
        assert_equal ["b@example.com"], Contact.from_api("emails" => [{ "value" => "b@example.com" }]).emails
        assert_empty Contact.from_api("primary_email" => nil, "emails" => nil).emails
      end

      def test_unusable_emails_are_dropped
        contact = Contact.from_api("primary_email" => "", "emails" => [{ "value" => nil }, { "value" => "nope" }])

        assert_empty contact.emails
      end

      def test_tags_are_read_from_a_list_a_string_or_objects
        assert_equal %w[one two], Contact.from_api("tags" => %w[one two]).tags
        assert_equal ["one", "two words"], Contact.from_api("tags" => "one, two words").tags
        assert_equal %w[one two], Contact.from_api("tags" => [{ "name" => "one" }, { "name" => "two" }]).tags
        assert_empty Contact.from_api("tags" => nil).tags
        assert_empty Contact.from_api("tags" => "").tags
      end

      def test_tagged
        contact = build_contact(tags: ["giveluv-inactive"])

        assert contact.tagged?("giveluv-inactive")
        refute contact.tagged?("giveluv-active")
      end

      def test_phones_are_collected_primary_first_as_givebutter_writes_them
        contact = Contact.from_api("primary_phone" => "+15305550100",
                                   "phones" => [{ "value" => "(530) 555-0101" }, { "value" => "+15305550100" }, "x"])

        assert_equal ["+15305550100", "(530) 555-0101", "x"], contact.phones
        assert_empty Contact.from_api("primary_phone" => nil, "phones" => nil).phones
      end

      def test_phone_and_address_say_whether_the_contact_has_any
        contact = build_contact(phones: ["garbage"], addresses: [build_givebutter_address])

        assert_predicate contact, :phone?
        assert_predicate contact, :address?
        refute_predicate build_contact, :phone?
        refute_predicate build_contact, :address?
      end

      def test_phone_and_address_can_be_asked_about_a_particular_one
        contact = build_contact(phones: ["(530) 555-0100"],
                                addresses: [build_givebutter_address(line1: "12 Main St.", zip: "96097-1234")])

        assert contact.phone?("+15305550100")
        refute contact.phone?("+15305550199")
        assert contact.address?(build_address(street: "12 MAIN ST"))
        refute contact.address?(build_address(street: "12 Main St", unit: "Apt 4"))
        refute contact.address?(build_address(city: "Mt Shasta"))
      end

      def test_the_usual_abbreviations_spell_the_same_place
        address = build_givebutter_address(line1: "2639 S Old Stage Rd", city: "Mt Shasta", zip: "96067-2014")

        assert address.same_place?(build_address(street: "2639 South Old Stage Road", city: "Mount Shasta",
                                                 zip: "96067"))
        assert build_givebutter_address(line1: "P.O. Box 242").same_place?(build_address(street: "PO Box 242"))
        refute address.same_place?(build_address(street: "2369 S Old Stage Rd", city: "Mt Shasta", zip: "96067"))
      end

      def test_a_highway_is_the_same_place_however_it_is_called
        address = build_givebutter_address(line1: "2325 Highway 97", city: "Weed", zip: "96094")

        assert address.same_place?(build_address(street: "2325 US-97", city: "Weed", zip: "96094"))
        assert address.same_place?(build_address(street: "2325 US Hwy 97", city: "Weed", zip: "96094"))
      end

      def test_an_address_off_by_a_slip_is_near_but_not_the_same_place
        [["3051 Blue Bell Dr", "3050 Blue Bell Dr"],
         ["1224A Davis Placed Rd.", "1224 Davis Place Rd"],
         ["305 Terry Lynn", "305 Terry Lynn Avenue"],
         ["404 N Mount Shasta Blvd # 358", "404 North Mount Shasta Boulevard"],
         ["PO Box 1441", "P.O. Box 1451"]].each do |have, given|
          address = build_givebutter_address(line1: have)

          refute address.same_place?(build_address(street: given)), "#{have} vs #{given}"
          assert address.near?(build_address(street: given)), "#{have} vs #{given}"
        end
      end

      def test_a_mistyped_town_or_a_zip_off_or_missing_is_near
        address = build_givebutter_address(line1: "550-725 Day Rd", city: "McArthhur", zip: "96056")

        assert address.near?(build_address(street: "550-725 Day Road", city: "McArthur", zip: "96056"))
        assert address.near?(build_address(street: "550-725 Day Rd", city: "McArthhur", zip: "96065"))
        assert address.near?(build_address(street: "550-725 Day Rd", city: "McArthhur", zip: nil))
        refute address.near?(build_address(street: "550-725 Day Rd", city: "McArthhur", state: "OR", zip: "96056"))
      end

      def test_a_different_house_box_street_or_town_is_not_near
        address = build_givebutter_address(line1: "12 Main St")

        refute address.near?(build_address(street: "1200 Main St"))
        refute address.near?(build_address(street: "12 Oak Ave"))
        refute address.near?(build_address(street: "12 Main St", city: "Redding"))
        refute address.near?(build_address(street: "PO Box 12"))
        refute build_givebutter_address(line1: "PO Box 1441").near?(build_address(street: "PO Box 1551"))
        refute build_givebutter_address(line1: "PO Box 1441").near?(build_address(street: "1551 Village Way"))
      end

      def test_the_contact_says_whether_it_holds_a_near_address
        contact = build_contact(addresses: [build_givebutter_address(line1: "12 Main St", line2: "Apt 4")])

        assert contact.near_address?(build_address(street: "12 Main St"))
        refute contact.address?(build_address(street: "12 Main St"))
        refute contact.near_address?(build_address(street: "9 Elm St"))
      end

      def test_an_address_split_differently_across_its_lines_is_the_same_place
        address = build_givebutter_address(line1: "710 Pine Street", line2: "#13")

        assert address.same_place?(build_address(street: "710 Pine Street, #13"))
      end

      def test_addresses_keep_their_id
        contact = Contact.from_api("addresses" => [{ "id" => 77, "address_1" => "12 Main St" }])

        assert_equal "77", contact.addresses.first.id
      end

      def test_addresses_are_read_as_givebutter_sends_them
        contact = Contact.from_api("addresses" => [{ "address_1" => "12 Main St.", "address_2" => "", "city" => "Yreka",
                                                     "state" => "CA", "zipcode" => "96097-1234", "country" => "USA",
                                                     "is_primary" => true }, "not a hash"])

        assert_equal [Address.new(line1: "12 Main St.", line2: nil, city: "Yreka", state: "CA", zip: "96097-1234",
                                  country: "USA", primary: true)], contact.addresses
      end

      def test_names_for_update_use_the_contacts_own_name_when_it_has_a_last_name
        contact = build_contact(first_name: "Chris", last_name: "Donor")

        assert_equal %w[Chris Donor], contact.names_for_update(build_person)
      end

      def test_names_for_update_split_a_whole_name_held_in_the_first_name_field
        contact = build_contact(first_name: "Jack & Patricia Graham", last_name: "")

        assert_equal ["Jack & Patricia", "Graham"], contact.names_for_update(build_person)
      end

      def test_names_for_update_fall_back_to_the_persons_last_name_for_a_one_word_contact
        assert_equal %w[Cher Adopter], build_contact(first_name: "Cher", last_name: "").names_for_update(build_person)
        assert_equal %w[Pat Adopter], build_contact(first_name: "", last_name: " ").names_for_update(build_person)
      end

      def test_names_for_update_cope_with_a_blank_first_name_too
        assert_equal %w[Jack Graham],
                     build_contact(first_name: "", last_name: "Jack Graham").names_for_update(build_person)
        assert_equal %w[Pat Graham], build_contact(first_name: "", last_name: "Graham").names_for_update(build_person)
      end

      def test_names_for_update_are_nil_when_no_pair_can_be_made
        assert_nil build_contact(first_name: "Cher", last_name: "").names_for_update(build_person(last_name: ""))
        assert_nil build_contact(first_name: "", last_name: "Graham").names_for_update(build_person(first_name: ""))
        assert_nil build_contact(first_name: "", last_name: "").names_for_update(build_person(first_name: "",
                                                                                              last_name: ""))
      end

      def test_company_contacts_are_recognised
        assert_predicate Contact.from_api("type" => "company"), :company?
        refute_predicate Contact.from_api("type" => "individual"), :company?
        refute_predicate Contact.from_api({}), :company?
      end

      def test_missing_tags_ignores_case
        contact = build_contact(tags: %w[Donor giveluv])

        assert_equal ["Foster"], contact.missing_tags(%w[GiveLuv Foster donor])
      end

      def test_subscription_is_read_from_booleans_and_their_string_forms
        [true, "true", 1, "1"].each do |value|
          assert_predicate Contact.from_api("is_email_subscribed" => value), :subscribed?, value.inspect
        end

        [false, "false", 0, nil, ""].each do |value|
          refute_predicate Contact.from_api("is_email_subscribed" => value), :subscribed?, value.inspect
        end
      end
    end
  end
end
