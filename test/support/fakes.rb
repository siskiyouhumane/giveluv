# frozen_string_literal: true

module Giveluv
  module TestSupport
    # Stands in for ShelterluvAPI. Each person is registered with the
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

    # Stands in for a Shelterluv donations report: donors carrying gifts,
    # answered whole whatever `since` is, as the real one answers them.
    FakeDonations = Struct.new(:rows) do
      def people(since: nil) = rows.each # rubocop:disable Lint/UnusedMethodArgument
    end

    # Stands in for GivebutterAPI, recording every write it is asked to make.
    class FakeGivebutter
      Creation = Data.define(:person, :tags, :emails)
      Tagging = Data.define(:contact_id, :tags)
      Phone = Data.define(:contact_id, :number, :names, :texting_off)
      Address = Data.define(:contact_id, :address, :names, :country)
      Transaction = Data.define(:contact_id, :gift, :campaign)
      Note = Data.define(:contact_id, :text)

      # `gifts` are the transactions created through this fake; `lookups`
      # the batches of emails asked about; `transactions_asked` the
      # contacts whose transactions were read (nil for all of them).
      attr_reader :creations, :taggings, :phones, :addresses, :gifts, :notes, :calls, :fetched, :lookups,
                  :transactions_asked

      # `transactions` are the records Givebutter already holds, as hashes
      # with an "internal_note", answered as the gem's records.
      def initialize(contacts = [], transactions: [])
        @contacts = contacts
        @existing_transactions = transactions.map { |attributes| ::Givebutter::Transaction.new(attributes) }
        @gifts = []
        @notes = []
        @lookups = []
        @transactions_asked = []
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

      def contacts_with_emails(emails)
        @lookups << emails
        @contacts.select { |contact| contact.emails.intersect?(emails) }
      end

      # A transaction without a contact_id counts as anyone's.
      def transactions(contact: nil)
        @transactions_listed = true
        @transactions_asked << contact&.id
        @existing_transactions.select do |transaction|
          contact.nil? || transaction.contact_id.nil? || transaction.contact_id.to_s == contact.id.to_s
        end.each
      end

      def add_note(contact, text)
        attempt(:note, contact.emails.first)
        @notes << Note.new(contact_id: contact.id, text: text)
        nil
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
          raise(::Givebutter::NotFoundError.new(status: 404, body: "Not found"))
      end

      def create_contact(person, tags:, emails: [])
        attempt(:create, person.email)
        @creations << Creation.new(person: person, tags: tags, emails: emails)
        Contact.new(id: (@next_id += 1).to_s, first_name: person.first_name, last_name: person.last_name,
                    emails: [person.email, *emails].compact, tags: tags, subscribed: true)
      end

      def add_tags(contact, tags)
        attempt(:tags, contact.emails.first)
        @taggings << Tagging.new(contact_id: contact.id, tags: tags)
        nil
      end

      def set_phone(contact, number, names:, texting_off: false)
        attempt(:phone, contact.emails.first)
        @phones << Phone.new(contact_id: contact.id, number: number, names: names, texting_off: texting_off)
        nil
      end

      def set_address(contact, address, names:, country:)
        attempt(:address, contact.emails.first)
        @addresses << Address.new(contact_id: contact.id, address: address, names: names, country: country)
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
