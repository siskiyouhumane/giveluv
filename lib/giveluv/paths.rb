# frozen_string_literal: true

module Giveluv
  # Where giveluv keeps its files, following the XDG Base Directory spec:
  # hand-edited files under the config home, the database under the state home.
  class Paths
    APP = "giveluv"

    def initialize(env: ENV, home: Dir.home)
      @env = env
      @home = home
    end

    def config_dir
      File.join(base("XDG_CONFIG_HOME", ".config"), APP)
    end

    def state_dir
      File.join(base("XDG_STATE_HOME", ".local/state"), APP)
    end

    def config_file
      File.join(config_dir, "config.yml")
    end

    def exclusions_file
      File.join(config_dir, "exclusions.txt")
    end

    def database_file
      File.join(state_dir, "giveluv.db")
    end

    private

    # The spec says a relative XDG path is invalid and must be ignored.
    def base(variable, fallback)
      value = @env[variable].to_s
      value.start_with?("/") ? value : File.join(@home, fallback)
    end
  end
end
