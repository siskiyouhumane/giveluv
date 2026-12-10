# frozen_string_literal: true

module Giveluv
  # The slice of Givebutter the sync uses, through the givebutter gem, with
  # giveluv's own rules about what to send: list every contact, create one,
  # add tags, add a phone number or address, and record a gift. A Givebutter
  # export (GivebutterExport) answers `contacts` from a file.
  class GivebutterAPI
    # `logger`, when given, sees each request the gem makes.
    def self.connect(config, logger: nil)
      new(::Givebutter::Client.new(api_key: config.givebutter_api_key, base_url: config.givebutter_url,
                                   logger: logger))
    end

    def initialize(client)
      @client = client
    end

    # Lazily enumerates every contact in the account.
    def contacts
      return to_enum(:contacts) unless block_given?

      @client.contacts.each { |record| yield Contact.from_api(record.to_h) }
    end

    # The contacts holding any of these email addresses, which Givebutter
    # matches exactly, ignoring case, against every address on a contact.
    def contacts_with_emails(emails)
      @client.contacts.each(email: emails).map { |record| Contact.from_api(record.to_h) }
    end

    # Lazily enumerates the account's transactions, as the gem's records:
    # every one, or with `contact`, only that contact's.
    def transactions(contact: nil, &)
      return to_enum(:transactions, contact: contact) unless block_given?

      @client.transactions.each(**{ contacts: contact&.id }.compact, &)
    end

    # Records a gift as an offline transaction on the contact, under the
    # campaign with `campaign` as its code, which Givebutter insists on.
    # The gift's id goes in the transaction's external id, labelled with
    # the gift's source (Shelterluv, Mightycause), which is how a later run
    # knows it is there already; both are in the internal note too, where
    # people see them.
    def create_transaction(contact, gift, campaign:)
      @client.transactions.create(contact_id: contact.id.to_i, campaign_code: campaign, amount: gift.amount,
                                  method: gift.payment, transacted_at: gift.at.getutc.iso8601,
                                  external_id: gift.id, external_label: gift.source,
                                  internal_note: gift.internal_note)
      nil
    end

    # Leaves a note in the contact's timeline, where people see what
    # changed and when.
    def add_note(contact, text)
      @client.contacts.activities(contact.id).create(type: "note", subject: "giveluv", note: text)
      nil
    end

    # One contact, by id. Raises Givebutter::NotFoundError when there is no
    # such contact.
    def contact(id)
      Contact.from_api(@client.contacts.find(id).to_h)
    end

    # Creates a subscribed contact for a person, or, for one without an
    # email, a contact with the name and tags alone. Only those are sent,
    # so a bad phone number or address can't sink the contact; those
    # follow separately. Givebutter also dedupes a new contact against
    # existing phone numbers, so leaving the phone out keeps two people who
    # share one from being merged.
    def create_contact(person, tags:, emails: [])
      fields = { first_name: person.first_name, last_name: person.last_name }
      fields.merge!(primary_email: person.email, email_subscription: true) if person.email
      fields[:tags] = tags
      # Givebutter's schema says a list of strings; the API wants objects.
      fields[:emails] = emails.map { |email| { value: email, type: "personal" } } unless emails.empty?
      Contact.from_api(@client.contacts.create(**fields).to_h)
    end

    # Adds tags to a contact, keeping the ones it already has. (Sending
    # `tags` on an update replaces them.)
    def add_tags(contact, tags)
      @client.contacts.add_tags(contact.id, tags)
      nil
    end

    # Adds a phone number to a contact, as its primary, under `names`, the
    # first and last name to send. With `texting_off`, text messages are
    # switched off too, which is only for a contact giveluv has just
    # created: people gave a number for the adoption, not for texts. The
    # numbers the contact already has are never removed, not even when a
    # reviewed conflict is applied: a phone number is only ever added.
    def set_phone(contact, number, names:, texting_off: false)
      fields = { phones: [{ value: number, is_primary: true }] }
      fields[:sms_opt_in] = false if texting_off
      update(contact, names, fields)
    end

    # Adds a postal address to a contact, as its primary. The mail
    # subscription isn't mentioned. The addresses the contact already has
    # stay, no longer primary: Givebutter's API returns a contact's
    # addresses without ids, so its `remove_address_ids` can't name them.
    def set_address(contact, address, names:, country:)
      fields = { addresses: [{ address_1: address.street, address_2: address.unit, city: address.city,
                               state: address.state, zipcode: address.zip, country: country, is_primary: true }] }
      update(contact, names, fields)
    end

    private

    # A name rides along because Givebutter requires one on every update;
    # nothing else about the contact is sent.
    def update(contact, names, fields)
      first_name, last_name = names
      @client.contacts.update(contact.id, first_name: first_name, last_name: last_name, **fields)
      nil
    end
  end
end
