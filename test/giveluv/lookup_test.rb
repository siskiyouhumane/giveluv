# frozen_string_literal: true

require "test_helper"

module Giveluv
  class LookupTest < Minitest::Test
    include TestSupport

    def setup
      @pat = build_contact(id: "1", emails: ["pat@example.com", "pat@work.test"])
      @sam = build_contact(id: "2", emails: ["sam@example.com"])
      @twin = build_contact(id: "3", emails: ["sam@example.com"])
      @givebutter = FakeGivebutter.new([@pat, @sam, @twin])
      @lookup = Lookup.new(@givebutter)
    end

    def test_prefetch_asks_for_every_new_address_in_batches_and_never_twice
      emails = Array.new(60) { |index| "person#{index}@example.com" }

      @lookup.prefetch(emails + ["PAT@example.com", nil, "junk", "pat@example.com"])
      @lookup.prefetch(["pat@example.com", "sam@example.com"])

      assert_equal [50, 11, 1], @givebutter.lookups.map(&:size)
      assert_equal ["sam@example.com"], @givebutter.lookups.last
    end

    def test_a_single_address_is_looked_up_when_asked_for
      assert_equal @pat, @lookup["Pat@Example.com"]
      assert_equal @pat, @lookup["pat@work.test"]
      assert_nil @lookup["nobody@example.com"]
      assert_nil @lookup[nil]
      assert_equal [["pat@example.com"], ["pat@work.test"], ["nobody@example.com"]], @givebutter.lookups
    end

    def test_match_finds_the_contact_under_any_of_the_persons_emails_asking_once
      person = build_person(emails: ["nobody@example.com", "pat@work.test"])

      assert_equal [@pat, "pat@work.test"], @lookup.match(person)
      assert_nil @lookup.match(build_person(email: "none@example.com"))
      assert_equal [["nobody@example.com", "pat@work.test"], ["none@example.com"]], @givebutter.lookups
    end

    def test_the_first_contact_seen_keeps_a_shared_address_and_the_rest_are_still_counted
      @lookup.prefetch(["sam@example.com"])

      assert_equal @sam, @lookup["sam@example.com"]
      assert_equal 2, @lookup.size
      assert_equal [@sam, @twin], @lookup.to_a
      assert_includes @lookup, "sam@example.com"
      assert_includes @lookup, "pat@work.test"
    end
  end
end
