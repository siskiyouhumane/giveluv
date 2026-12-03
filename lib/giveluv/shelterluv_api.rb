# frozen_string_literal: true

module Giveluv
  # The slice of Shelterluv the sync reads, through the shelterluv gem:
  # every person, or everyone who adopted, as Giveluv::Person records. A
  # Shelterluv export (ShelterluvExport) answers the same questions from a
  # file.
  class ShelterluvAPI
    # `logger`, when given, sees each request the gem makes.
    def self.connect(config, logger: nil)
      new(::Shelterluv::Client.new(api_key: config.shelterluv_api_key, base_url: config.shelterluv_url,
                                   logger: logger))
    end

    def initialize(client)
      @client = client
    end

    # Lazily enumerates every person record, most recently added first.
    # With `since`, only people added to Shelterluv at or after that time.
    def people(since: nil, &)
      return to_enum(:people, since: since) unless block_given?

      each_person({ from: since }, &)
    end

    # Lazily enumerates everyone who has adopted an animal, most recently
    # added first. With `since`, only people who adopted at or after that
    # time.
    def adopters(since: nil, &)
      return to_enum(:adopters, since: since) unless block_given?

      each_person({ type: "adopter", from: since }, &)
    end

    private

    def each_person(params)
      @client.people.each(**params.compact) { |record| yield Person.from_api(record.to_h) }
    end
  end
end
