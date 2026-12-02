# frozen_string_literal: true

module Giveluv
  # What a sync does to one Givebutter contact: the tags it lacks, the further
  # email addresses a new contact gets, and for the phone number and the
  # address, :add, :present (the contact has one already), :unusable (can't
  # be read), :skipped (a company contact) or :none (Shelterluv has none).
  #
  # Whatever Givebutter already holds is taken as correct: a contact with a
  # phone number keeps it and gets none from Shelterluv, however different,
  # and likewise for addresses and emails. Only a blank is filled.
  Changes = Data.define(:tags, :emails, :phone, :address) do
    # The changes for a person who is new to Givebutter, when `contact` is
    # nil, or who matched an existing contact. `tags` are the tags the
    # person should carry and `emails` the person's further addresses that
    # no contact has yet.
    def self.plan(person, contact, tags:, emails:)
      new(tags: contact ? contact.missing_tags(tags) : tags, emails: contact ? [] : emails,
          phone: phone(person, contact), address: address(person, contact))
    end

    # A company matched through its point of contact's email gets the tags
    # only: a person's emails, phone number and address don't belong on it.
    def self.phone(person, contact)
      return :none if person.raw_phone.nil?
      return :unusable if person.phone.nil?
      return :skipped if contact&.company?

      contact&.phone? ? :present : :add
    end

    def self.address(person, contact)
      return :none if person.address.nil?
      return :skipped if contact&.company?

      contact&.address? ? :present : :add
    end

    def any? = !tags.empty? || !emails.empty? || phone == :add || address == :add
  end
end
