# frozen_string_literal: true

module Giveluv
  module Givebutter
    # The slice of the Givebutter API the sync uses: list every contact,
    # create one, add its phone and address, and turn an inactive one active.
    class Client
      SERVICE = "Givebutter"
      PAGE_SIZE = 100 # the API's maximum

      def initialize(api_key:, base_url: Config::DEFAULTS.fetch("givebutter_url"), **http_options)
        @http = HTTP.new(service: SERVICE, base_url: base_url, token: api_key, **http_options)
      end

      # Lazily enumerates every contact in the account.
      def contacts
        return to_enum(:contacts) unless block_given?

        page = 1
        loop do
          body = @http.get("contacts", page: page, per_page: PAGE_SIZE)
          records = Array(body["data"])
          records.each { |attributes| yield Contact.from_api(attributes) }

          break if records.empty? || body.dig("links", "next").nil?

          page += 1
        end
      end

      # Creates a contact for a Shelterluv person. Only the name and email
      # are sent, so a bad phone number or address can't sink the contact;
      # those follow separately. `external_id` records where it came from.
      def create_contact(person, tags:, subscribed:)
        body = @http.post("contacts", {
                            first_name: person.first_name,
                            last_name: person.last_name,
                            primary_email: person.email,
                            external_id: "shelterluv-#{person.id}",
                            email_subscription: subscribed,
                            tags: tags
                          })
        Contact.from_api(unwrap(body))
      end

      # Adds the person's phone number. Text messages stay switched off:
      # adopters gave a number for the adoption, not for texts.
      def add_phone(contact, person)
        update(contact, person, phones: [{ value: person.phone, is_primary: true }], sms_opt_in: false)
      end

      # Adds the person's postal address. An inactive contact is also
      # unsubscribed from mail, to keep it out of mailed appeals.
      def add_address(contact, person, country:, subscribed:)
        address = person.address
        fields = { addresses: [{ address_1: address.street, address_2: address.unit, city: address.city,
                                 state: address.state, zipcode: address.zip, country: country, is_primary: true }] }
        fields[:address_subscription] = false unless subscribed
        update(contact, person, fields)
      end

      # Re-subscribes a contact giveluv created as inactive, then swaps its
      # tags. The subscriptions go first: if a later step fails the contact
      # still carries the inactive tag, so the next --force run finishes the job.
      def activate_contact(contact, add_tag:, remove_tag:)
        update(contact, contact, email_opt_in: true, address_subscription: true)
        @http.post("contacts/#{contact.id}/tags/add", { tags: [add_tag] })
        @http.post("contacts/#{contact.id}/tags/remove", { tags: [remove_tag] })
        nil
      end

      private

      # The name rides along because Givebutter requires one on every update.
      def update(contact, named, fields)
        @http.put("contacts/#{contact.id}", { first_name: named.first_name, last_name: named.last_name }.merge(fields))
        nil
      end

      # Single-resource responses are sometimes wrapped in a "data" envelope.
      def unwrap(body)
        body.is_a?(Hash) && body["data"].is_a?(Hash) ? body["data"] : body
      end
    end
  end
end
