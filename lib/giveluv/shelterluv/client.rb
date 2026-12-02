# frozen_string_literal: true

module Giveluv
  module Shelterluv
    # Read-only access to the Shelterluv API. The API has no write endpoints.
    class Client
      SERVICE = "Shelterluv"
      PAGE_SIZE = 100 # the API's maximum

      # Shelterluv scopes each key per feed, and answers a feed outside the
      # key's scope with an empty 403 that says nothing about why.
      SCOPE_HINT = "the API key has no People scope. Grant it in Shelterluv under Configuration, " \
                   "Integrations, API Keys."

      def initialize(api_key:, base_url: Config::DEFAULTS.fetch("shelterluv_url"), **http_options)
        @http = HTTP.new(service: SERVICE, base_url: base_url, token: api_key, **http_options)
      end

      # Lazily enumerates every person record, most recently added first.
      # With `since`, only people added to Shelterluv at or after that time.
      def people(since: nil, &)
        return to_enum(:people, since: since) unless block_given?

        each_person({}, since, &)
      end

      # Lazily enumerates everyone who has adopted an animal, most recently
      # added first. With `since`, only people who adopted at or after that
      # time.
      def adopters(since: nil, &)
        return to_enum(:adopters, since: since) unless block_given?

        each_person({ type: "adopter" }, since, &)
      end

      private

      def each_person(params, since, &)
        params = params.merge(from: since.to_i) if since
        each_record("people", params) { |attributes| yield Person.from_api(attributes) }
      rescue AuthenticationError => e
        raise unless e.status == 403

        raise AuthenticationError.new(service: SERVICE, status: 403, body: SCOPE_HINT)
      end

      def each_record(resource, params, &)
        offset = 0
        loop do
          page = @http.get(resource, params.merge(limit: PAGE_SIZE, offset: offset))
          records = records_in(page, resource)
          records.each(&)

          break if records.empty? || !more?(page, records)

          offset += records.size
        end
      end

      # The API wraps each page as { "people" => [...], "has_more" => true },
      # though its published schema describes a bare array. Accept both.
      def records_in(page, resource)
        return page if page.is_a?(Array)

        failed = !page.is_a?(Hash) || page["success"].to_s == "0"
        raise APIError.new(service: SERVICE, status: 200, body: page) if failed

        Array(page[resource])
      end

      def more?(page, records)
        return records.size == PAGE_SIZE if page.is_a?(Array)

        [true, 1, "true", "1"].include?(page.fetch("has_more") { records.size == PAGE_SIZE })
      end
    end
  end
end
