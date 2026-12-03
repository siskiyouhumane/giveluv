# frozen_string_literal: true

require "yaml"

module Giveluv
  # Settings from the YAML config file. For the two API keys, an environment
  # variable wins over the file, so the file can be omitted entirely.
  class Config
    DEFAULTS = {
      "country" => "US",
      "ignore_attributes" => [],
      "campaign" => nil,
      "notes" => true,
      "shelterluv_url" => "https://new.shelterluv.com",
      "givebutter_url" => "https://api.givebutter.com"
    }.freeze

    API_KEYS = {
      "shelterluv_api_key" => "SHELTERLUV_API_KEY",
      "givebutter_api_key" => "GIVEBUTTER_API_KEY"
    }.freeze

    TEMPLATE = <<~YAML
      # giveluv configuration.
      #
      # This file holds API keys: keep it readable only by you (chmod 600).
      # SHELTERLUV_API_KEY and GIVEBUTTER_API_KEY in the environment override
      # the keys below.
      shelterluv_api_key:
      givebutter_api_key:

      # Shelterluv attributes that should not become Givebutter tags.
      ignore_attributes: []

      # Shelterluv addresses carry no country, so this one is sent to Givebutter.
      country: US

      # The code of the Givebutter campaign that gifts from donor files are
      # recorded under (Campaigns in the dashboard; `giveluv mightycause
      # --campaign CODE` overrides it). Givebutter requires one.
      campaign:

      # Leave a note in a contact's timeline in Givebutter saying what giveluv
      # changed on it and when. Set false to leave the timelines alone.
      notes: true
    YAML

    attr_reader :path

    def self.load(path, env: ENV)
      new(read(path), env: env, path: path)
    end

    def self.read(path)
      return {} unless File.exist?(path)

      data = YAML.safe_load_file(path) || {}
      raise ConfigError, "#{path} must contain a YAML mapping of settings" unless data.is_a?(Hash)

      data.transform_keys(&:to_s)
    rescue Psych::Exception => e
      raise ConfigError, "#{path} is not valid YAML: #{e.message}"
    end
    private_class_method :read

    def initialize(settings = {}, env: ENV, path: nil)
      @settings = DEFAULTS.merge(settings.compact)
      @env = env
      @path = path
    end

    def shelterluv_api_key = api_key("shelterluv_api_key")
    def givebutter_api_key = api_key("givebutter_api_key")
    def shelterluv_url = @settings.fetch("shelterluv_url")
    def givebutter_url = @settings.fetch("givebutter_url")
    def country = @settings.fetch("country").to_s

    # The campaign code gifts are recorded under, or nil when none is set.
    def campaign
      code = @settings["campaign"].to_s.strip
      code.empty? ? nil : code
    end

    # Whether to leave a note on each contact changed. On unless switched off.
    def notes? = ![false, "false", "no", 0].include?(@settings.fetch("notes"))

    # Whether a Shelterluv attribute is one the config says to leave out of
    # Givebutter. Matching ignores case.
    def ignored_attribute?(name)
      Array(@settings.fetch("ignore_attributes")).any? { |ignored| ignored.to_s.strip.casecmp?(name.to_s.strip) }
    end

    # True when the config file exists and other users on this machine can
    # read the API keys in it.
    def world_readable?
      !path.nil? && File.exist?(path) && File.stat(path).mode.anybits?(0o077)
    end

    private

    def api_key(name)
      variable = API_KEYS.fetch(name)
      value = [@env[variable], @settings[name]].map { |v| v.to_s.strip }.find { |v| !v.empty? }
      return value if value

      raise ConfigError, "Missing #{name}. Set #{variable} or add #{name} to #{path || 'the config file'}."
    end
  end
end
