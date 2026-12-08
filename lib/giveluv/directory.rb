# frozen_string_literal: true

module Giveluv
  # Every Givebutter contact, findable by any of its email addresses, or,
  # for a person who has none, by name together with a phone number or an
  # address. This is what people are deduped against.
  class Directory
    include Enumerable

    def initialize(contacts = [])
      @by_email = {}
      @by_name = {}
      @contacts = []
      contacts.each { |contact| add(contact) }
    end

    # When two contacts share an address, the first one seen keeps it.
    # Companies are not filed by name: a person is never one.
    def add(contact)
      @contacts << contact
      contact.emails.each { |email| @by_email[email] ||= contact }
      name = Name.squash("#{contact.first_name} #{contact.last_name}")
      (@by_name[name] ||= []) << contact unless contact.company? || name.empty?
      self
    end
    alias << add

    def size = @contacts.size

    # Every contact, in the order Givebutter listed them.
    def each(&) = @contacts.each(&)

    def [](email)
      @by_email[Email.normalize(email)]
    end

    # The contact holding any of the person's emails, primary first, and
    # the email it was found under; for a person without an email, the
    # contact their name found and what else matched (see by_name); or nil.
    def match(person)
      return by_name(person) if person.emails.empty?

      person.emails.each do |email|
        contact = @by_email[email]
        return [contact, email] if contact
      end
      nil
    end

    def include?(email) = !self[email].nil?

    private

    # A contact with the person's name that also has their phone number
    # (:name_and_phone) or their address (:name_and_address); or else one
    # with no email of its own and nothing that contradicts the person
    # (:name_alone), as a contact made from an earlier emailless row is.
    # A contact with an email is never claimed by name alone: a gift
    # recorded on the wrong namesake can't be taken back through the API,
    # while a duplicate contact can be merged.
    def by_name(person)
      candidates = @by_name.fetch(Name.squash(person.name), [])
      found(candidates, :name_and_phone) { |contact| person.phone && contact.phone?(person.phone) } ||
        found(candidates, :name_and_address) { |contact| person.address && contact.address?(person.address) } ||
        found(candidates, :name_alone) { |contact| contact.emails.empty? && !contradicts?(contact, person) }
    end

    def found(candidates, how, &)
      contact = candidates.find(&)
      contact && [contact, how]
    end

    # Whether the contact holds a phone number or an address other than
    # the person's, where the person has one to compare.
    def contradicts?(contact, person)
      (person.phone && contact.phone? && !contact.phone?(person.phone)) ||
        (person.address && contact.address? && !contact.address?(person.address) &&
          !contact.near_address?(person.address))
    end
  end
end
