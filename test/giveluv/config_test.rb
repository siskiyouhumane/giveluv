# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ConfigTest < Minitest::Test
    def setup
      @dir = Dir.mktmpdir("giveluv-config")
      @path = File.join(@dir, "config.yml")
    end

    def teardown
      super
      FileUtils.remove_entry(@dir)
    end

    def test_notes_are_on_unless_switched_off
      assert_predicate Config.new, :notes?
      assert_predicate Config.new({ "notes" => "yes" }), :notes?
      refute_predicate Config.new({ "notes" => false }), :notes?
      refute_predicate Config.new({ "notes" => "false" }), :notes?
    end

    def test_every_donation_is_recorded_unless_the_file_leaves_some_out
      config = Config.new

      assert_empty config.ignored_funds + config.ignored_donors + config.ignored_transactions
      refute_predicate config, :covered_fees_alone?

      config = Config.new({ "ignore_funds" => ["Grant (Development)", " MOU ", ""], "ignore_donors" => "SISK-P-1",
                            "ignore_transactions" => %w[SISK-T-41 SISK-T-42], "covered_fees_alone" => true })

      assert_equal ["Grant (Development)", "MOU"], config.ignored_funds
      assert_equal [["SISK-P-1"], %w[SISK-T-41 SISK-T-42]], [config.ignored_donors, config.ignored_transactions]
      assert_predicate config, :covered_fees_alone?
    end

    def test_a_covered_fee_alone_is_a_gift_only_when_the_file_says_so
      refute_predicate Config.new({ "covered_fees_alone" => "no" }), :covered_fees_alone?
      refute_predicate Config.new({ "covered_fees_alone" => nil }), :covered_fees_alone?
      assert_predicate Config.new({ "covered_fees_alone" => "yes" }), :covered_fees_alone?
    end

    def test_the_campaign_is_optional_and_trimmed
      assert_nil Config.new.campaign
      assert_nil Config.new({ "campaign" => " " }).campaign
      assert_equal "YBLI3G", Config.new({ "campaign" => " YBLI3G " }).campaign
    end

    def test_shelterluv_donations_go_under_their_own_campaign_when_one_is_named
      general = Config.new({ "campaign" => "YBLI3G" })
      own = Config.new({ "campaign" => "YBLI3G", "shelterluv_campaign" => " JKZEDJ " })

      assert_equal "YBLI3G", general.campaign_for("Shelterluv")
      assert_equal "JKZEDJ", own.campaign_for("Shelterluv")
      assert_equal "YBLI3G", own.campaign_for("Mightycause")
      assert_equal "JKZEDJ", Config.new({ "shelterluv_campaign" => "JKZEDJ" }).campaign_for("Shelterluv")
      assert_nil Config.new({ "shelterluv_campaign" => "JKZEDJ" }).campaign_for("Mightycause")
    end

    def test_reads_api_keys_from_the_file
      write_config("shelterluv_api_key: sl-file\ngivebutter_api_key: gb-file\n")
      config = Config.load(@path, env: {})

      assert_equal "sl-file", config.shelterluv_api_key
      assert_equal "gb-file", config.givebutter_api_key
    end

    def test_environment_variables_win_over_the_file
      write_config("shelterluv_api_key: sl-file\ngivebutter_api_key: gb-file\n")
      config = Config.load(@path, env: { "SHELTERLUV_API_KEY" => "sl-env", "GIVEBUTTER_API_KEY" => "gb-env" })

      assert_equal "sl-env", config.shelterluv_api_key
      assert_equal "gb-env", config.givebutter_api_key
    end

    def test_environment_variables_are_enough_without_a_file
      config = Config.load(@path, env: { "SHELTERLUV_API_KEY" => "sl-env", "GIVEBUTTER_API_KEY" => "gb-env" })

      assert_equal "sl-env", config.shelterluv_api_key
      assert_equal "gb-env", config.givebutter_api_key
    end

    def test_a_blank_environment_variable_falls_back_to_the_file
      write_config("shelterluv_api_key: sl-file\n")
      config = Config.load(@path, env: { "SHELTERLUV_API_KEY" => "  " })

      assert_equal "sl-file", config.shelterluv_api_key
    end

    def test_a_missing_key_names_both_places_to_set_it
      write_config("shelterluv_api_key:\n")
      error = assert_raises(ConfigError) { Config.load(@path, env: {}).shelterluv_api_key }

      assert_includes error.message, "SHELTERLUV_API_KEY"
      assert_includes error.message, @path
    end

    def test_defaults
      config = Config.new

      assert_equal "US", config.country
      assert_equal "https://new.shelterluv.com", config.shelterluv_url
      assert_equal "https://api.givebutter.com", config.givebutter_url
    end

    def test_the_file_overrides_defaults
      write_config("country: CA\nignore_attributes: [Do Not Adopt]\n")
      config = Config.load(@path, env: {})

      assert_equal "CA", config.country
      assert config.ignored_attribute?("do not adopt")
      refute config.ignored_attribute?("Foster")
    end

    def test_settings_left_blank_in_the_file_keep_their_defaults
      write_config("ignore_attributes:\ncountry:\n")
      config = Config.load(@path, env: {})

      refute config.ignored_attribute?("Foster")
      assert_equal "US", config.country
    end

    def test_invalid_yaml_is_a_config_error
      write_config("shelterluv_api_key: [unclosed\n")

      error = assert_raises(ConfigError) { Config.load(@path, env: {}) }
      assert_includes error.message, @path
    end

    def test_yaml_that_is_not_a_mapping_is_a_config_error
      write_config("- just\n- a list\n")

      assert_raises(ConfigError) { Config.load(@path, env: {}) }
    end

    def test_the_template_is_a_loadable_config_with_the_default_settings
      write_config(Config::TEMPLATE)
      config = Config.load(@path, env: {})

      assert_equal "US", config.country
      assert_raises(ConfigError) { config.givebutter_api_key }
    end

    def test_world_readable_reflects_the_file_mode
      write_config("country: US\n")

      File.chmod(0o644, @path)

      assert_predicate Config.load(@path, env: {}), :world_readable?

      File.chmod(0o600, @path)

      refute_predicate Config.load(@path, env: {}), :world_readable?
    end

    def test_a_missing_file_is_not_world_readable
      refute_predicate Config.load(@path, env: {}), :world_readable?
    end

    private

    def write_config(text)
      File.write(@path, text)
    end
  end
end
