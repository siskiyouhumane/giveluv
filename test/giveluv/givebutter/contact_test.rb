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
