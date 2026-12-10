# frozen_string_literal: true

require "csv"

module Giveluv
  # A spreadsheet of what a sync would do, one row per person read, written
  # for someone reviewing the changes before they are made.
  #
  # `source` names where the people came from: Shelterluv, or the kind of
  # file imported. It appears in the ID column's header and in the reasons.
  class Report
    SOURCE = "Shelterluv"

    HEADERS = [
      "Action", "Reason", "First name", "Last name", "Email", "Secondary email", "Phone",
      "Street", "Unit", "City", "State", "ZIP", "Attributes",
      "Tags to add", "Emails to add", "Phone change", "Address change", "Amount", "Gift date", "Gift",
      "#{SOURCE} ID", "Givebutter ID", "Givebutter name", "Givebutter phone", "Givebutter address", "Matched on"
    ].freeze

    ACTIONS = {
      created: "Create",
      updated: "Update",
      existing: "Skip",
      excluded: "Skip",
      invalid_email: "Skip",
      anonymous: "Skip",
      duplicate: "Skip",
      repeat: "Skip",
      no_name: "Skip",
      failed: "Failed"
    }.freeze

    REASONS = {
      created: "Not in Givebutter yet; new contact, subscribed",
      updated: "Already in Givebutter; changed as marked",
      existing: "Already in Givebutter with nothing to add",
      excluded: "On the exclusion list",
      invalid_email: "No usable email address",
      anonymous: "Anonymous donor; nothing to load",
      duplicate: "Same email as an earlier person in this list",
      repeat: "Same donor as an earlier person in this list",
      no_name: "No name in #{SOURCE}",
      failed: "Givebutter rejected the contact"
    }.freeze

    # The reason on a Create row for a person with no email.
    CREATED_WITHOUT_EMAIL = "Not in Givebutter yet; new contact without an email"

    # How a match by name reads in the Matched on column.
    MATCHES = {
      name_and_phone: "Name and phone",
      name_and_address: "Name and address",
      name_alone: "Name; the contact has no email"
    }.freeze

    CHANGES = {
      add: "Add",
      present: "Givebutter has it already",
      conflict: "Differs; see the conflict report",
      near: "Nearly the same; see the conflict report",
      unusable: "Not usable",
      skipped: "Not added to a company",
      none: nil
    }.freeze

    GIFTS = {
      recorded: "Record",
      gift_present: "Already in Givebutter",
      gift_unattached: "Not recorded: no contact",
      gift_refunded: "Refunded; not recorded",
      gift_reversed: "Refunded since it was recorded; remove it in Givebutter",
      gift_rejected: "Givebutter rejected it"
    }.freeze

    # Excel and friends treat a cell starting with one of these as a formula.
    FORMULA_TRIGGER = /\A[=+\-@\t\r]/

    # Tells Excel the file is UTF-8, so accented names survive.
    BYTE_ORDER_MARK = "﻿"

    attr_reader :entries, :source

    def initialize(entries = [], source: SOURCE)
      @entries = entries.dup
      @source = source
    end

    def headers = HEADERS.map { |header| header.sub(SOURCE, source) }

    # People type their own details into applications, so a value is never
    # allowed to reach a spreadsheet as a formula. A leading apostrophe makes
    # it plain text.
    def self.safe(value)
      value.is_a?(String) && value.match?(FORMULA_TRIGGER) ? "'#{value}" : value
    end

    # A value read back from a report: the apostrophe `safe` added is
    # dropped, and a blank is nil.
    def self.unsafe(value)
      text = value.to_s.strip.delete_prefix("'")
      text.empty? ? nil : text
    end

    # Adds a Sync::Entry.
    def <<(entry)
      @entries << entry
      self
    end

    def size = @entries.size

    # A report holding only, or everything but, the people with these outcomes.
    def only(*outcomes) = self.class.new(@entries.select { |entry| outcomes.include?(entry.outcome) }, source: source)
    def except(*outcomes) = self.class.new(@entries.reject { |entry| outcomes.include?(entry.outcome) }, source: source)

    def to_csv
      CSV.generate do |csv|
        csv << headers
        @entries.each { |entry| csv << row(entry).map { |value| self.class.safe(value) } }
      end
    end

    def write(path)
      File.write(path, BYTE_ORDER_MARK + to_csv)
    end

    private

    def row(entry)
      [
        ACTIONS.fetch(entry.outcome), reason(entry),
        *details(entry.person), *changes(entry.changes), *gift(entry), *identity(entry)
      ]
    end

    # A repeat donor's row is skipped as a person but not as a gift, which
    # the reason says so the Skip isn't read as a lost gift.
    def reason(entry)
      return CREATED_WITHOUT_EMAIL if entry.outcome == :created && entry.person.email.nil?

      text = REASONS.fetch(entry.outcome).sub(SOURCE, source)
      entry.outcome == :repeat && entry.gift == :recorded ? "#{text}; their gift is still recorded" : text
    end

    # The person's id, the contact matched, and how.
    def identity(entry)
      [entry.person.id, entry.contact&.id, contact_name(entry.contact), *contact_details(entry.contact),
       matched_on(entry)]
    end

    # The person as Shelterluv has them: name, emails, phone, address, attributes.
    def details(person)
      [person.first_name, person.last_name, person.email || person.raw_email, list(person.secondary_emails),
       phone(person), *address(person.address), list(person.attributes)]
    end

    # Which of the person's emails found the Givebutter contact (a match on
    # the secondary one deserves a second look), or what a name match
    # rested on.
    def matched_on(entry)
      return nil if entry.matched_on.nil?
      return MATCHES.fetch(entry.matched_on) if entry.matched_on.is_a?(Symbol)

      entry.matched_on == entry.person.email ? "Primary email" : "Secondary email"
    end

    # The number as it will be sent, written readably; or, when Shelterluv's
    # number can't be used, what Shelterluv has, marked as such.
    def phone(person)
      return Phone.display(person.phone) if person.phone

      "#{person.raw_phone} (not usable)" if person.raw_phone
    end

    def address(address)
      address ? [address.street, address.unit, address.city, address.state, address.zip] : Array.new(5)
    end

    def changes(changes)
      return Array.new(4) if changes.nil?

      [list(changes.tags), list(changes.emails), CHANGES.fetch(changes.phone), CHANGES.fetch(changes.address)]
    end

    # The gift on the row and what became of it; blank for a person without one.
    def gift(entry)
      gift = entry.person.gift
      return Array.new(3) if gift.nil?

      [gift.amount_text, gift.at.strftime("%Y-%m-%d"), entry.gift && GIFTS.fetch(entry.gift)]
    end

    def list(items)
      items.empty? ? nil : items.join(", ")
    end

    # The matched contact's name, so a shared email under another name stands out.
    def contact_name(contact)
      contact && [contact.first_name, contact.last_name].reject(&:empty?).join(" ")
    end

    # What the matched contact holds now, so a conflict can be judged.
    def contact_details(contact)
      contact ? [Conflicts.phones(contact), Conflicts.addresses(contact)] : Array.new(2)
    end
  end
end
