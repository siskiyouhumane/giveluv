# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ChangesTest < Minitest::Test
    def setup
      @person = build_person(phone: "+15305550100", address: build_address)
    end

    def test_a_new_contact_gets_everything
      changes = Changes.plan(@person, nil, tags: ["GT2026"], emails: ["pat@work.test"])

      assert_equal Changes.new(tags: ["GT2026"], emails: ["pat@work.test"], phone: :add, address: :add), changes
      assert_predicate changes, :any?
      refute_predicate changes, :conflict?
    end

    def test_a_contact_with_a_blank_has_it_filled
      changes = Changes.plan(@person, build_contact, tags: [], emails: [])

      assert_equal Changes.new(tags: [], emails: [], phone: :add, address: :add), changes
    end

    def test_a_contact_with_the_same_phone_and_address_however_written_has_nothing_to_do
      contact = build_contact(phones: ["(530) 555-0100"],
                              addresses: [build_givebutter_address(line1: "12 MAIN STREET", zip: "96097-1234")])

      changes = Changes.plan(@person, contact, tags: [], emails: [])

      assert_equal Changes.new(tags: [], emails: [], phone: :present, address: :present), changes
      refute_predicate changes, :any?
      refute_predicate changes, :conflict?
    end

    def test_a_contact_with_a_different_phone_and_address_keeps_them_and_is_a_conflict
      contact = build_contact(phones: ["+15305550199"], addresses: [build_givebutter_address(line1: "9 Elm St")])

      changes = Changes.plan(@person, contact, tags: [], emails: [])

      assert_equal Changes.new(tags: [], emails: [], phone: :conflict, address: :conflict), changes
      refute_predicate changes, :any?
      assert_predicate changes, :conflict?
    end

    def test_a_contact_with_nearly_the_same_address_keeps_it_and_is_a_conflict_to_look_at
      contact = build_contact(phones: ["+15305550100"],
                              addresses: [build_givebutter_address(line1: "12 Main St.", line2: "Apt 4")])

      changes = Changes.plan(@person, contact, tags: [], emails: [])

      assert_equal Changes.new(tags: [], emails: [], phone: :present, address: :near), changes
      refute_predicate changes, :any?
      assert_predicate changes, :conflict?
    end

    def test_a_company_is_never_given_a_phone_or_address_and_is_no_conflict
      company = build_contact(type: "company", phones: ["+15305550199"])

      changes = Changes.plan(@person, company, tags: ["GT2026"], emails: [])

      assert_equal Changes.new(tags: ["GT2026"], emails: [], phone: :skipped, address: :skipped), changes
      refute_predicate changes, :conflict?
    end

    def test_an_unusable_phone_is_neither_added_nor_a_conflict
      person = build_person(phone: nil, raw_phone: "call me")

      assert_equal :unusable, Changes.plan(person, build_contact(phones: ["+15305550199"]), tags: [], emails: []).phone
    end
  end
end
