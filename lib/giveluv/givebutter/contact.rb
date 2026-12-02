# frozen_string_literal: true

module Giveluv
  module Givebutter
    # A postal address already on a Givebutter contact, as Givebutter sent it.
    Address = Data.define(:line1, :line2, :city, :state, :zip, :country, :primary) do
      def self.from_api(attributes)
        new(
          line1: presence(attributes["address_1"]), line2: presence(attributes["address_2"]),
          city: presence(attributes["city"]), state: presence(attributes["state"]),
          zip: presence(attributes["zipcode"]), country: presence(attributes["country"]),
          primary: [true, 1, "1", "true"].include?(attributes["is_primary"])
        )
      end

      def self.presence(value)
        text = value.to_s.strip
        text.empty? ? nil : text
      end
    end

    # A Givebutter contact, reduced to what the sync needs.
    Contact = Data.define(:id, :type, :first_name, :last_name, :emails, :phones, :addresses, :tags, :subscribed) do
      def self.from_api(attributes)
        new(
          id: attributes["id"].to_s,
          type: attributes["type"].to_s == "company" ? "company" : "individual",
          first_name: attributes["first_name"].to_s,
          last_name: attributes["last_name"].to_s,
          emails: emails_from(attributes),
          phones: phones_from(attributes),
          addresses: addresses_from(attributes["addresses"]),
          tags: tags_from(attributes["tags"]),
          subscribed: [true, 1, "1", "true"].include?(attributes["is_email_subscribed"])
        )
      end

      # Every address on the contact, primary first, normalized and unique.
      def self.emails_from(attributes)
        additional = Array(attributes["emails"]).map { |email| email.is_a?(Hash) ? email["value"] : email }
        [attributes["primary_email"], *additional].filter_map { |email| Email.normalize(email) }.uniq
      end

      # Every phone number on the contact as Givebutter has it, primary first.
      def self.phones_from(attributes)
        additional = Array(attributes["phones"]).map { |phone| phone.is_a?(Hash) ? phone["value"] : phone }
        [attributes["primary_phone"], *additional].map { |phone| phone.to_s.strip }.reject(&:empty?).uniq
      end

      def self.addresses_from(value)
        Array(value).grep(Hash).map { |address| Address.from_api(address) }
      end

      # Givebutter's schema calls `tags` a string in responses but takes an
      # array in requests, so cope with a list, a comma-separated string, or
      # a list of objects.
      def self.tags_from(value)
        list = value.is_a?(String) ? value.split(",") : Array(value)
        list.map { |tag| (tag.is_a?(Hash) ? tag["name"] : tag).to_s.strip }.reject(&:empty?)
      end

      def initialize(id:, first_name:, last_name:, emails:, tags:, subscribed:, type: "individual", phones: [],
                     addresses: [])
        super
      end

      def company? = type == "company"
      def tagged?(tag) = tags.include?(tag)
      alias_method :subscribed?, :subscribed

      # The tags among `wanted` the contact doesn't carry yet, ignoring case.
      def missing_tags(wanted)
        wanted.reject { |tag| tags.any? { |have| have.casecmp?(tag) } }
      end

      def phone? = !phones.empty?
      def address? = !addresses.empty?

      # The first and last name to send with an update, which Givebutter
      # requires on every one. A contact with one of them blank, as those
      # imported with the whole name in one field have, gets what it has
      # split on its last word; a one-word name borrows the person's other
      # name; and when no pair can be made the result is nil: the update
      # can't be sent.
      def names_for_update(person)
        first, last = [first_name, last_name].map(&:strip)
        return [first, last] unless first.empty? || last.empty?

        words = "#{first} #{last}".split
        return [words[0..-2].join(" "), words.last] if words.size > 1

        borrowed_names(words.first, person, last_blank: last.empty?)
      end

      # The one word the contact has, paired with the person's other name; or
      # both the person's names when the contact has no name at all. Nil when
      # that still leaves a blank.
      def borrowed_names(word, person, last_blank:)
        pair = if word.nil? then [person.first_name, person.last_name]
               elsif last_blank then [word, person.last_name]
               else [person.first_name, word]
               end
        pair.map!(&:strip)
        pair.any?(&:empty?) ? nil : pair
      end
    end
  end
end
