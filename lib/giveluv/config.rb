# frozen_string_literal: true

require "yaml"

module Giveluv
  # Settings from the YAML config file. For the two API keys, an environment
  # variable wins over the file, so the file can be omitted entirely.
  class Config
    DEFAULTS = {
      "active_months" => 24,
      "active_tag" => "giveluv-active",
      "inactive_tag" => "giveluv-inactive",
      "country" => "US",
      "shelterluv_url" => "https://new.shelterluv.com/api/v1/",
      "givebutter_url" => "https://api.givebutter.com/v1/"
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

      # Adopters whose latest adoption is older than this many months are
      # created in Givebutter unsubscribed and tagged inactive.
      active_months: 24

      # Tags giveluv applies to the contacts it creates.
      active_tag: giveluv-active
      inactive_tag: giveluv-inactive

      # Shelterluv addresses carry no country, so this one is sent to Givebutter.
      country: US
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
    def active_tag = @settings.fetch("active_tag").to_s
    def inactive_tag = @settings.fetch("inactive_tag").to_s
    def country = @settings.fetch("country").to_s

    def active_months
      months = Integer(@settings.fetch("active_months"), exception: false)
      return months if months&.positive?

      raise ConfigError, "active_months must be a positive whole number of months"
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
