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
      "shelterluv_campaign" => nil,
      "ignore_funds" => [],
      "ignore_donors" => [],
      "ignore_transactions" => [],
      "covered_fees_alone" => false,
      "notes" => true,
      "shelterluv_url" => "https://new.shelterluv.com",
      "givebutter_url" => "https://api.givebutter.com"
    }.freeze

    # The setting that names a source's own campaign, where it has one.
    SOURCE_CAMPAIGNS = { "Shelterluv" => "shelterluv_campaign" }.freeze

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

      # The code of the Givebutter campaign that gifts are recorded under
      # (Campaigns in the dashboard; --campaign CODE overrides it).
      # Givebutter requires one.
      campaign:

      # The campaign for donations made in Shelterluv, when they should go
      # under one of their own; left blank, they go under `campaign`. A
      # campaign that was never published takes them just the same, and
      # has no public page.
      shelterluv_campaign:

      # Donations in a Shelterluv donations report that should not become
      # gifts in Givebutter: those under these funds (the report's Fund / GL
      # Code: a grant entered as a donation, say), those from these people
      # (the report's Person ID: a test record, say), and these very
      # donations (the report's Transaction ID: a check that was also
      # entered in Givebutter by hand, say).
      ignore_funds: []
      ignore_donors: []
      ignore_transactions: []

      # Whether a card fee a customer covered on an adoption or other
      # payment, with no donation alongside, is recorded as a gift. Shelterluv
      # lists each as a "Covered Fee Donation" of a few dollars. (A fee
      # covered on top of a donation is never part of the gift.)
      covered_fees_alone: false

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
    def campaign = code("campaign")

    # The campaign for gifts from `source` ("Shelterluv", "Mightycause"):
    # the source's own, when the config names one, or else `campaign`.
    def campaign_for(source)
      own = SOURCE_CAMPAIGNS[source.to_s]
      (own && code(own)) || campaign
    end

    # Whether to leave a note on each contact changed. On unless switched off.
    def notes? = on?("notes")

    # The Shelterluv funds, Person IDs and Transaction IDs whose donations
    # are left out of Givebutter, and whether a covered fee with no donation
    # alongside counts as a gift. It doesn't unless switched on.
    def ignored_funds = list("ignore_funds")
    def ignored_donors = list("ignore_donors")
    def ignored_transactions = list("ignore_transactions")
    def covered_fees_alone? = [true, "true", "yes", 1].include?(@settings.fetch("covered_fees_alone"))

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

    def on?(name) = ![false, "false", "no", 0].include?(@settings.fetch(name))

    def code(name)
      value = @settings[name].to_s.strip
      value.empty? ? nil : value
    end

    def list(name) = Array(@settings.fetch(name)).map { |item| item.to_s.strip }.reject(&:empty?)

    def api_key(name)
      variable = API_KEYS.fetch(name)
      value = [@env[variable], @settings[name]].map { |v| v.to_s.strip }.find { |v| !v.empty? }
      return value if value

      raise ConfigError, "Missing #{name}. Set #{variable} or add #{name} to #{path || 'the config file'}."
    end
  end
end
