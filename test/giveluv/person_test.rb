# frozen_string_literal: true

require "test_helper"

module Giveluv
  class PersonTest < Minitest::Test
    def test_builds_from_an_api_record
      person = Person.from_api(
        "Internal-ID" => "1503822", "ID" => "381", "Firstname" => " Pat ", "Lastname" => "Adopter",
        "Email" => "Pat@Example.com", "Phone" => "+1-530-555-0100", "Animal_ids" => %w[1 2]
      )

      assert_equal "+15305550100", person.phone
      assert_equal "1503822", person.id
      assert_equal "Pat", person.first_name
      assert_equal "Adopter", person.last_name
      assert_equal "pat@example.com", person.email
    end

    def test_falls_back_to_the_display_id_without_an_internal_one
      assert_equal "381", Person.from_api("ID" => 381).id
    end

    def test_an_unusable_email_is_nil
      assert_nil Person.from_api("Internal-ID" => "1", "Email" => "").email
      assert_nil Person.from_api("Internal-ID" => "1", "Email" => "n/a").email
      assert_nil Person.from_api("Internal-ID" => "1").email
    end

    def test_raw_email_keeps_what_shelterluv_holds_even_when_unusable
      assert_equal "Pat@Example.com", Person.from_api("Email" => " Pat@Example.com ").raw_email
      assert_equal "n/a", Person.from_api("Email" => "n/a").raw_email
      assert_nil Person.from_api("Email" => "  ").raw_email
    end

    def test_phone_is_normalized_and_the_original_is_kept
      person = Person.from_api("Phone" => " (530) 555-0100 ")

      assert_equal "+15305550100", person.phone
      assert_equal "(530) 555-0100", person.raw_phone
    end

    def test_an_unusable_phone_is_nil_but_the_original_is_kept
      person = Person.from_api("Phone" => "555-0100")

      assert_nil person.phone
      assert_equal "555-0100", person.raw_phone
    end

    def test_a_missing_phone_is_nil_both_ways
      [{}, { "Phone" => "" }, { "Phone" => "  " }].each do |attributes|
        person = Person.from_api(attributes)

        assert_nil person.phone
        assert_nil person.raw_phone
      end
    end

    def test_builds_an_address_when_every_required_part_is_present
      person = Person.from_api("Street" => " 12 Main St ", "Apartment" => "Apt 4", "City" => "Yreka",
                               "State" => "CA", "Zip" => "96097")

      assert_equal Address.new(street: "12 Main St", unit: "Apt 4", city: "Yreka", state: "CA", zip: "96097"),
                   person.address
    end

    def test_a_blank_apartment_is_nil
      person = Person.from_api("Street" => "12 Main St", "Apartment" => " ", "City" => "Yreka",
                               "State" => "CA", "Zip" => "96097")

      assert_nil person.address.unit
    end

    def test_an_address_needs_a_street_and_one_of_city_state_and_zip
      assert_nil Person.from_api("City" => "Yreka", "State" => "CA", "Zip" => "96097").address
      assert_nil Person.from_api("Street" => "12 Main St").address
      assert_equal Address.new(street: "12 Main St", unit: nil, city: "Yreka", state: nil, zip: nil),
                   Person.from_api("Street" => "12 Main St", "City" => "Yreka", "State" => " ").address
    end

    def test_an_address_is_complete_only_with_street_city_state_and_zip
      complete = { "Street" => "12 Main St", "City" => "Yreka", "State" => "CA", "Zip" => "96097" }

      assert_predicate Person.from_api(complete).address, :complete?
      %w[City State Zip].each do |missing|
        refute_predicate Person.from_api(complete.merge(missing => " ")).address, :complete?, missing
      end
    end

    def test_attributes_are_read_from_objects_names_or_a_comma_separated_string
      objects = [{ "Internal-ID" => "1", "AttributeName" => "Foster", "Publish" => "No" }, { "AttributeName" => " " }]

      assert_equal ["Foster"], Person.from_api("Attributes" => objects).attributes
      assert_equal %w[Foster Volunteer], Person.from_api("Attributes" => %w[Foster Volunteer Foster]).attributes
      assert_equal %w[Foster Volunteer], Person.from_api("Attributes" => "Foster, Volunteer").attributes
      assert_empty Person.from_api("Attributes" => nil).attributes
      assert_empty build_person.attributes
    end

    def test_the_dangerous_flag_becomes_an_attribute_under_any_spelling
      { "Dangerous" => "Yes", "IsDangerous" => true, "Dangerous-Flag" => "1",
        "is_dangerous" => " TRUE " }.each do |k, v|
        assert_equal ["Dangerous"], Person.from_api(k => v).attributes, "#{k.inspect} => #{v.inspect}"
      end
    end

    def test_an_unset_dangerous_flag_adds_nothing
      [nil, false, 0, "0", "No", "", "false"].each do |value|
        assert_empty Person.from_api("Dangerous" => value).attributes, value.inspect
      end
    end

    def test_the_dangerous_flag_follows_the_attributes_and_is_not_repeated
      person = Person.from_api("Attributes" => %w[Foster Dangerous], "Dangerous" => "Yes")

      assert_equal %w[Foster Dangerous], person.attributes
      assert_equal %w[Foster Dangerous], Person.from_api("Attributes" => ["Foster"], "Dangerous" => "Yes").attributes
    end

    def test_a_secondary_email_is_kept_after_the_primary_under_any_spelling
      person = Person.from_api("Email" => "Pat@Example.com", "Secondary Email" => " PAT@work.test ")

      assert_equal %w[pat@example.com pat@work.test], person.emails
      assert_equal "pat@example.com", person.email
      assert_equal ["pat@work.test"], person.secondary_emails
      assert_equal ["pat@work.test"], Person.from_api("SecondaryEmail" => "pat@work.test").emails
    end

    def test_an_unusable_or_repeated_secondary_email_is_dropped
      assert_equal ["pat@example.com"],
                   Person.from_api("Email" => "pat@example.com", "Secondary Email" => "n/a").emails
      assert_equal ["pat@example.com"],
                   Person.from_api("Email" => "pat@example.com", "Secondary Email" => "PAT@example.com").emails
    end

    def test_a_usable_secondary_email_stands_in_for_an_unusable_primary
      person = Person.from_api("Email" => "none", "Secondary Email" => "pat@work.test")

      assert_equal "pat@work.test", person.email
      assert_equal "none", person.raw_email
    end

    def test_a_name_in_capitals_is_written_in_title_case
      person = Person.from_api("Firstname" => "MARY ANN", "Lastname" => "O'BRIEN-SMITH")

      assert_equal "Mary Ann", person.first_name
      assert_equal "O'Brien-Smith", person.last_name
    end

    def test_a_name_with_any_lowercase_letter_is_left_as_typed
      assert_equal "McDonald", Person.from_api("Lastname" => "McDonald").last_name
      assert_equal "de la Cruz", Person.from_api("Lastname" => "de la Cruz").last_name
      assert_equal "", Person.from_api("Lastname" => "  ").last_name
    end

    def test_key_is_the_email_or_else_the_name
      assert_equal "pat@example.com", build_person.key
      assert_equal "name:patadopter", build_person(email: nil).key
      assert_equal build_person(email: nil).key, build_person(email: nil, first_name: "PAT", last_name: "Adopter").key
    end

    def test_anonymous_is_off_unless_said
      refute_predicate build_person, :anonymous?
      assert_predicate build_person(anonymous: true), :anonymous?
    end

    def test_named
      assert_predicate build_person, :named?
      assert_predicate build_person(first_name: "", last_name: "Cher"), :named?
      refute_predicate build_person(first_name: " ", last_name: ""), :named?
    end

    def test_phone_address_and_raw_email_are_optional_when_building_by_hand
      person = Person.new(id: "1", first_name: "Pat", last_name: "Adopter", email: "pat@example.com")

      assert_nil person.phone
      assert_nil person.raw_phone
      assert_nil person.address
      assert_equal "pat@example.com", person.raw_email
    end

    def test_raw_phone_defaults_to_the_phone_when_building_by_hand
      assert_equal "+15305550100", build_person(phone: "+15305550100").raw_phone
    end

    def test_name_joins_whichever_parts_are_present
      assert_equal "Pat Adopter", build_person.name
      assert_equal "Pat", build_person(last_name: "").name
      assert_equal "", build_person(first_name: "", last_name: "").name
    end
  end
end
