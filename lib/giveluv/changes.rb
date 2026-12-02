# frozen_string_literal: true

module Giveluv
  # What a sync does to one Givebutter contact: the tags it lacks, the further
  # email addresses a new contact gets, and for the phone number and the
  # address, :add (the contact has none), :present (the contact has that very
  # one), :conflict (the contact has a different one, which it keeps),
  # :unusable (can't be read), :skipped (a company contact) or :none (the
  # source has none).
  #
  # Whatever Givebutter already holds is taken as correct: a contact with a
  # phone number keeps it and gets none from the source, however different,
  # and likewise for addresses and emails. Only a blank is filled. A conflict
  # is reported, for a person to settle, never resolved here.
  Changes = Data.define(:tags, :emails, :phone, :address) do
    # The changes for a person who is new to Givebutter, when `contact` is
    # nil, or who matched an existing contact. `tags` are the tags the
    # person should carry and `emails` the person's further addresses that
    # no contact has yet.
    def self.plan(person, contact, tags:, emails:)
      new(tags: contact ? contact.missing_tags(tags) : tags, emails: contact ? [] : emails,
          phone: phone(person, contact), address: address(person, contact))
    end

    def self.phone(person, contact)
      return :none if person.raw_phone.nil?
      return :unusable if person.phone.nil?

      change(contact, has: contact&.phone?, same: -> { contact.phone?(person.phone) })
    end

    def self.address(person, contact)
      return :none if person.address.nil?

      change(contact, has: contact&.address?, same: -> { contact.address?(person.address) })
    end

    # A company matched through its point of contact's email gets the tags
    # only: a person's emails, phone number and address don't belong on it.
    def self.change(contact, has:, same:)
      return :skipped if contact&.company?
      return :add unless has

      same.call ? :present : :conflict
    end

    def any? = !tags.empty? || !emails.empty? || phone == :add || address == :add

    # Whether the contact holds a phone number or address that differs from
    # the source's.
    def conflict? = phone == :conflict || address == :conflict
  end
end
