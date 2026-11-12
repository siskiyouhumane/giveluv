# frozen_string_literal: true

require "test_helper"

module Giveluv
  class PathsTest < Minitest::Test
    def test_defaults_follow_the_xdg_spec
      paths = Paths.new(env: {}, home: "/home/pat")

      assert_equal "/home/pat/.config/giveluv/config.yml", paths.config_file
      assert_equal "/home/pat/.config/giveluv/exclusions.txt", paths.exclusions_file
      assert_equal "/home/pat/.local/state/giveluv/giveluv.db", paths.database_file
    end

    def test_xdg_variables_relocate_each_directory
      env = { "XDG_CONFIG_HOME" => "/etc/xdg-pat", "XDG_STATE_HOME" => "/var/state-pat" }
      paths = Paths.new(env: env, home: "/home/pat")

      assert_equal "/etc/xdg-pat/giveluv", paths.config_dir
      assert_equal "/var/state-pat/giveluv", paths.state_dir
    end

    def test_relative_or_empty_xdg_variables_are_ignored
      env = { "XDG_CONFIG_HOME" => "relative/config", "XDG_STATE_HOME" => "" }
      paths = Paths.new(env: env, home: "/home/pat")

      assert_equal "/home/pat/.config/giveluv", paths.config_dir
      assert_equal "/home/pat/.local/state/giveluv", paths.state_dir
    end
  end
end
