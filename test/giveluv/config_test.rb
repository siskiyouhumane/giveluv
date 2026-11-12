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

      assert_equal 24, config.active_months
      assert_equal "giveluv-active", config.active_tag
      assert_equal "giveluv-inactive", config.inactive_tag
      assert_equal "US", config.country
      assert_equal "https://new.shelterluv.com/api/v1/", config.shelterluv_url
      assert_equal "https://api.givebutter.com/v1/", config.givebutter_url
    end

    def test_the_file_overrides_defaults
      write_config("active_months: 36\nactive_tag: Adopter\ninactive_tag: Lapsed adopter\ncountry: CA\n")
      config = Config.load(@path, env: {})

      assert_equal "CA", config.country
      assert_equal 36, config.active_months
      assert_equal "Adopter", config.active_tag
      assert_equal "Lapsed adopter", config.inactive_tag
    end

    def test_settings_left_blank_in_the_file_keep_their_defaults
      write_config("active_months:\nactive_tag:\n")
      config = Config.load(@path, env: {})

      assert_equal 24, config.active_months
      assert_equal "giveluv-active", config.active_tag
    end

    def test_active_months_must_be_a_positive_whole_number
      [0, -3, "soon"].each do |value|
        assert_raises(ConfigError, "expected #{value.inspect} to be rejected") do
          Config.new({ "active_months" => value }).active_months
        end
      end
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

      assert_equal 24, config.active_months
      assert_equal "giveluv-inactive", config.inactive_tag
      assert_equal "US", config.country
      assert_raises(ConfigError) { config.givebutter_api_key }
    end

    def test_world_readable_reflects_the_file_mode
      write_config("active_months: 24\n")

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
