# frozen_string_literal: true

module Giveluv
  module TestSupport
    # Stands in for Shelterluv::Client. Each person is registered with the
    # time they were added and, if they adopted, the time of their most
    # recent adoption, which is what the real API's `from` filter compares
    # against on each feed.
    class FakeShelterluv
      attr_reader :queries

      def initialize
        @records = []
        @queries = []
      end

      def add(person, adopted_at: nil, added_at: adopted_at)
        @records << [person, added_at, adopted_at]
        self
      end

      def people(since: nil)
        @queries << [:people, since]
        @records.select { |_, added_at, _| since.nil? || added_at >= since }.map(&:first).each
      end

      def adopters(since: nil)
        @queries << [:adopters, since]
        @records.select { |_, _, adopted_at| adopted_at && (since.nil? || adopted_at >= since) }.map(&:first).each
      end
    end

    # Stands in for Givebutter::Client, recording every write it is asked to make.
    class FakeGivebutter
      Creation = Data.define(:person, :tags, :emails)
      Tagging = Data.define(:contact_id, :tags)
      Phone = Data.define(:contact_id, :number, :names, :texting_off, :replace) do
        def initialize(contact_id:, number:, names:, texting_off:, replace: false) = super
      end
      Address = Data.define(:contact_id, :address, :names, :country, :replace) do
        def initialize(contact_id:, address:, names:, country:, replace: false) = super
      end
      Transaction = Data.define(:contact_id, :gift, :campaign)

      # `gifts` are the transactions created through this fake.
      attr_reader :creations, :taggings, :phones, :addresses, :gifts, :calls, :fetched

      # `transactions` are the records Givebutter already holds, as its API
      # lists them: hashes with an "internal_note".
      def initialize(contacts = [], transactions: [])
        @contacts = contacts
        @existing_transactions = transactions
        @gifts = []
        @fetched = []
        @creations = []
        @taggings = []
        @phones = []
        @addresses = []
        @calls = []
        @errors = Hash.new { |hash, step| hash[step] = {} }
        @next_id = 9000
      end

      # Makes one step raise `error` for the contact with this email. The
      # step is :create (the default), :tags, :phone or :address.
      def fail_for(email, error, step: :create)
        @errors[step][email] = error
        self
      end

      def contacts = @contacts.each
      def transactions_listed? = @transactions_listed == true

      def transactions
        @transactions_listed = true
        @existing_transactions.each
      end

      def create_transaction(contact, gift, campaign:)
        attempt(:gift, contact.emails.first)
        @gifts << Transaction.new(contact_id: contact.id, gift: gift, campaign: campaign)
        nil
      end

      # One contact by id, or a 404 as the API would answer.
      def contact(id)
        @fetched << id.to_s
        @contacts.find { |contact| contact.id == id.to_s } ||
          raise(APIError.new(service: "Givebutter", status: 404, body: "Not found"))
      end

      def create_contact(person, tags:, emails: [])
        attempt(:create, person.email)
        @creations << Creation.new(person: person, tags: tags, emails: emails)
        Givebutter::Contact.new(id: (@next_id += 1).to_s, first_name: person.first_name, last_name: person.last_name,
                                emails: [person.email, *emails], tags: tags, subscribed: true)
      end

      def add_tags(contact, tags)
        attempt(:tags, contact.emails.first)
        @taggings << Tagging.new(contact_id: contact.id, tags: tags)
        nil
      end

      def set_phone(contact, number, names:, texting_off: false, replace: false)
        attempt(:phone, contact.emails.first)
        @phones << Phone.new(contact_id: contact.id, number: number, names: names, texting_off: texting_off,
                             replace: replace)
        nil
      end

      def set_address(contact, address, names:, country:, replace: false)
        attempt(:address, contact.emails.first)
        @addresses << Address.new(contact_id: contact.id, address: address, names: names, country: country,
                                  replace: replace)
        nil
      end

      private

      def attempt(step, email)
        @calls << [step, email]
        error = @errors[step][email]
        raise error if error
      end
    end

    # A clock that always reports the same moment.
    FixedClock = Data.define(:now)
  end
end
