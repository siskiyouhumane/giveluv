# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ExclusionsTest < Minitest::Test
    def test_parses_one_address_per_line
      exclusions = Exclusions.parse("pat@example.com\nsam@example.org\n")

      assert_equal 2, exclusions.size
      assert_includes exclusions, "pat@example.com"
      assert_includes exclusions, "sam@example.org"
    end

    def test_ignores_comments_blank_lines_and_surrounding_space
      exclusions = Exclusions.parse(<<~TEXT)
        # People who asked not to hear from us

          pat@example.com   # called the front desk, March
        #sam@example.org
      TEXT

      assert_equal ["pat@example.com"], exclusions.to_a
    end

    def test_matching_ignores_case_on_both_sides
      exclusions = Exclusions.parse("Pat@Example.com\n")

      assert_includes exclusions, "pat@example.com"
      assert_includes exclusions, "PAT@EXAMPLE.COM"
    end

    def test_lines_that_are_not_addresses_are_dropped
      exclusions = Exclusions.parse("not an email\npat@example.com\n")

      assert_equal ["pat@example.com"], exclusions.to_a
    end

    def test_nothing_matches_an_empty_list
      exclusions = Exclusions.new

      assert_empty exclusions
      refute_includes exclusions, "pat@example.com"
      refute_includes exclusions, nil
    end

    def test_a_missing_file_is_an_empty_list
      assert_empty Exclusions.load(File.join(Dir.tmpdir, "giveluv-no-such-file.txt"))
    end

    def test_loads_from_a_file
      Dir.mktmpdir("giveluv-exclusions") do |dir|
        path = File.join(dir, "exclusions.txt")
        File.write(path, "pat@example.com\n")

        assert_includes Exclusions.load(path), "pat@example.com"
      end
    end

    def test_the_template_excludes_nobody
      assert_empty Exclusions.parse(Exclusions::TEMPLATE)
    end
  end
end
