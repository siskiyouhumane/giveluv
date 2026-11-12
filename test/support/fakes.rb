# frozen_string_literal: true

module Giveluv
  module TestSupport
    # Stands in for Shelterluv::Client. Each person is registered with the
    # time of their most recent adoption, which is what the real API's
    # `from` filter compares against.
    class FakeShelterluv
      attr_reader :queries

      def initialize
        @adoptions = []
        @queries = []
      end

      def add(person, adopted_at:)
        @adoptions << [person, adopted_at]
        self
      end

      def adopters(since: nil)
        @queries << since
        @adoptions.select { |_, adopted_at| since.nil? || adopted_at >= since }.map(&:first).each
      end
    end

    # Stands in for Givebutter::Client, recording every write it is asked to make.
    class FakeGivebutter
      Creation = Data.define(:person, :tags, :subscribed)
      Activation = Data.define(:contact, :add_tag, :remove_tag)
      Phone = Data.define(:contact_id, :person)
      Address = Data.define(:contact_id, :person, :country, :subscribed)

      attr_reader :creations, :activations, :phones, :addresses, :calls

      def initialize(contacts = [])
        @contacts = contacts
        @creations = []
        @activations = []
        @phones = []
        @addresses = []
        @calls = []
        @errors = Hash.new { |hash, step| hash[step] = {} }
        @next_id = 9000
      end

      # Makes one step raise `error` for the person with this email. The
      # step is :create (the default), :phone or :address.
      def fail_for(email, error, step: :create)
        @errors[step][email] = error
        self
      end

      def contacts = @contacts.each

      def create_contact(person, tags:, subscribed:)
        attempt(:create, person)
        @creations << Creation.new(person: person, tags: tags, subscribed: subscribed)
        Givebutter::Contact.new(id: (@next_id += 1).to_s, first_name: person.first_name, last_name: person.last_name,
                                emails: [person.email], tags: tags, subscribed: subscribed)
      end

      def add_phone(contact, person)
        attempt(:phone, person)
        @phones << Phone.new(contact_id: contact.id, person: person)
        nil
      end

      def add_address(contact, person, country:, subscribed:)
        attempt(:address, person)
        @addresses << Address.new(contact_id: contact.id, person: person, country: country, subscribed: subscribed)
        nil
      end

      def activate_contact(contact, add_tag:, remove_tag:)
        @activations << Activation.new(contact: contact, add_tag: add_tag, remove_tag: remove_tag)
        nil
      end

      private

      def attempt(step, person)
        @calls << [step, person.email]
        error = @errors[step][person.email]
        raise error if error
      end
    end

    # A clock that always reports the same moment.
    FixedClock = Data.define(:now)
  end
end
