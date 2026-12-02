# frozen_string_literal: true

require "test_helper"

module Giveluv
  module Givebutter
    class DirectoryTest < Minitest::Test
      def test_finds_a_contact_by_any_of_its_addresses
        contact = build_contact(emails: ["pat@example.com", "pat@work.test"])
        directory = Directory.new([contact])

        assert_same contact, directory["pat@example.com"]
        assert_same contact, directory["pat@work.test"]
      end

      def test_lookups_normalize_the_address
        contact = build_contact(emails: ["pat@example.com"])
        directory = Directory.new([contact])

        assert_same contact, directory["  PAT@Example.com "]
        assert_includes directory, "PAT@EXAMPLE.COM"
      end

      def test_unknown_and_unusable_addresses_are_not_found
        directory = Directory.new([build_contact])

        assert_nil directory["sam@example.com"]
        assert_nil directory[nil]
        refute_includes directory, "not an email"
      end

      def test_the_first_contact_seen_keeps_a_shared_address
        first = build_contact(id: "1", emails: ["shared@example.com"])
        second = build_contact(id: "2", emails: ["shared@example.com", "second@example.com"])
        directory = Directory.new([first, second])

        assert_same first, directory["shared@example.com"]
        assert_same second, directory["second@example.com"]
      end

      def test_match_finds_a_contact_under_the_persons_primary_email_before_the_secondary
        primary = build_contact(id: "1", emails: ["pat@example.com"])
        secondary = build_contact(id: "2", emails: ["pat@work.test"])
        directory = Directory.new([primary, secondary])

        assert_equal [primary, "pat@example.com"],
                     directory.match(build_person(emails: %w[pat@example.com pat@work.test]))
        assert_equal [secondary, "pat@work.test"],
                     directory.match(build_person(emails: %w[new@example.com pat@work.test]))
        assert_nil directory.match(build_person(emails: ["new@example.com"]))
      end

      def test_size_counts_contacts_not_addresses
        directory = Directory.new([build_contact(id: "1", emails: ["a@example.com", "b@example.com"]),
                                   build_contact(id: "2", emails: [])])

        assert_equal 2, directory.size
      end

      def test_accepts_a_lazy_enumerator_and_later_additions
        directory = Directory.new([build_contact(id: "1", emails: ["a@example.com"])].each)
        directory << build_contact(id: "2", emails: ["b@example.com"])

        assert_equal 2, directory.size
        assert_includes directory, "b@example.com"
      end
    end
  end
end
