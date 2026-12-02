# frozen_string_literal: true

module Giveluv
  module Givebutter
    # The slice of the Givebutter API the sync uses: list every contact,
    # create one, add tags, and set its phone number or address.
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

      # Lazily enumerates every transaction in the account.
      def transactions(&block)
        return to_enum(:transactions) unless block_given?

        page = 1
        loop do
          body = @http.get("transactions", page: page, per_page: PAGE_SIZE)
          records = Array(body["data"])
          records.each(&block)

          break if records.empty? || body.dig("links", "next").nil?

          page += 1
        end
      end

      # Records a gift as an offline transaction on the contact, under the
      # campaign with `campaign` as its code, which Givebutter insists on.
      # The gift's id rides in the internal note, which is how a later run
      # knows it is there already.
      def create_transaction(contact, gift, campaign:)
        @http.post("transactions", { contact_id: contact.id.to_i, campaign_code: campaign, amount: gift.amount,
                                     method: gift.payment, transacted_at: gift.at.getutc.iso8601,
                                     internal_note: gift.internal_note })
        nil
      end

      # One contact, by id. Raises an APIError with status 404 when there is
      # no such contact.
      def contact(id)
        Contact.from_api(unwrap(@http.get("contacts/#{id}")))
      end

      # Creates a subscribed contact for a Shelterluv person. Only the name,
      # emails and tags are sent, so a bad phone number or address can't sink
      # the contact; those follow separately. Givebutter also dedupes a new
      # contact against existing phone numbers, so leaving the phone out
      # keeps two people who share one from being merged.
      def create_contact(person, tags:, emails: [])
        fields = { first_name: person.first_name, last_name: person.last_name, primary_email: person.email,
                   email_subscription: true, tags: tags }
        # Givebutter's schema says a list of strings; the API wants objects.
        fields[:emails] = emails.map { |email| { value: email, type: "personal" } } unless emails.empty?
        Contact.from_api(unwrap(@http.post("contacts", fields)))
      end

      # Adds tags to a contact, keeping the ones it already has. (Sending
      # `tags` on an update replaces them.)
      def add_tags(contact, tags)
        @http.post("contacts/#{contact.id}/tags/add", { tags: tags })
        nil
      end

      # Sets the phone number of a contact, under `names`, the first and
      # last name to send. With `texting_off`, text messages are switched
      # off too, which is only for a contact giveluv has just created: people
      # gave a number for the adoption, not for texts. With `replace`, as
      # when a reviewed conflict is applied, the numbers the contact has now
      # are removed in the same request, so the new one stands alone whatever
      # Givebutter does with a `phones` list.
      def set_phone(contact, number, names:, texting_off: false, replace: false)
        fields = { phones: [{ value: number, is_primary: true }] }
        fields[:sms_opt_in] = false if texting_off
        fields[:remove_phones] = contact.phones if replace && !contact.phones.empty?
        update(contact, names, fields)
      end

      # Sets the postal address of a contact. The mail subscription isn't
      # mentioned. With `replace`, the addresses the contact has now are
      # removed in the same request, by id.
      def set_address(contact, address, names:, country:, replace: false)
        fields = { addresses: [{ address_1: address.street, address_2: address.unit, city: address.city,
                                 state: address.state, zipcode: address.zip, country: country, is_primary: true }] }
        ids = contact.addresses.filter_map(&:id).map(&:to_i)
        fields[:remove_address_ids] = ids if replace && !ids.empty?
        update(contact, names, fields)
      end

      private

      # A name rides along because Givebutter requires one on every update;
      # nothing else about the contact is sent.
      def update(contact, names, fields)
        first_name, last_name = names
        @http.put("contacts/#{contact.id}", { first_name: first_name, last_name: last_name }.merge(fields))
        nil
      end

      # Single-resource responses are sometimes wrapped in a "data" envelope.
      def unwrap(body)
        body.is_a?(Hash) && body["data"].is_a?(Hash) ? body["data"] : body
      end
    end
  end
end
