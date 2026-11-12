# frozen_string_literal: true

module Giveluv
  module Givebutter
    # A Givebutter contact, reduced to what the sync needs.
    Contact = Data.define(:id, :first_name, :last_name, :emails, :tags, :subscribed) do
      def self.from_api(attributes)
        new(
          id: attributes["id"].to_s,
          first_name: attributes["first_name"].to_s,
          last_name: attributes["last_name"].to_s,
          emails: emails_from(attributes),
          tags: tags_from(attributes["tags"]),
          subscribed: [true, 1, "1", "true"].include?(attributes["is_email_subscribed"])
        )
      end

      # Every address on the contact, primary first, normalized and unique.
      def self.emails_from(attributes)
        additional = Array(attributes["emails"]).map { |email| email.is_a?(Hash) ? email["value"] : email }
        [attributes["primary_email"], *additional].filter_map { |email| Email.normalize(email) }.uniq
      end

      # Givebutter's schema calls `tags` a string in responses but takes an
      # array in requests, so cope with a list, a comma-separated string, or
      # a list of objects.
      def self.tags_from(value)
        list = value.is_a?(String) ? value.split(",") : Array(value)
        list.map { |tag| (tag.is_a?(Hash) ? tag["name"] : tag).to_s.strip }.reject(&:empty?)
      end

      def tagged?(tag) = tags.include?(tag)
      alias_method :subscribed?, :subscribed
    end
  end
end
