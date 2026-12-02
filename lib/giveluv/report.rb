# frozen_string_literal: true

require "csv"

module Giveluv
  # A spreadsheet of what a sync would do, one row per Shelterluv person,
  # written for someone reviewing the changes before they are made.
  class Report
    HEADERS = [
      "Action", "Reason", "First name", "Last name", "Email", "Secondary email", "Phone",
      "Street", "Unit", "City", "State", "ZIP", "Attributes",
      "Tags to add", "Emails to add", "Phone change", "Address change",
      "Shelterluv ID", "Givebutter ID", "Givebutter name", "Matched on"
    ].freeze

    ACTIONS = {
      created: "Create",
      updated: "Update",
      existing: "Skip",
      excluded: "Skip",
      invalid_email: "Skip",
      duplicate: "Skip",
      no_name: "Skip",
      failed: "Failed"
    }.freeze

    REASONS = {
      created: "Not in Givebutter yet; new contact, subscribed",
      updated: "Already in Givebutter; its blanks are filled as marked",
      existing: "Already in Givebutter with nothing to add",
      excluded: "On the exclusion list",
      invalid_email: "No usable email address",
      duplicate: "Same email as an earlier person in this list",
      no_name: "No name in Shelterluv",
      failed: "Givebutter rejected the contact"
    }.freeze

    CHANGES = {
      add: "Add",
      present: "Givebutter has one already",
      unusable: "Not usable",
      skipped: "Not added to a company",
      none: nil
    }.freeze

    # Excel and friends treat a cell starting with one of these as a formula.
    FORMULA_TRIGGER = /\A[=+\-@\t\r]/

    # Tells Excel the file is UTF-8, so accented names survive.
    BYTE_ORDER_MARK = "﻿"

    attr_reader :entries

    def initialize(entries = [])
      @entries = entries.dup
    end

    # People type their own details into applications, so a value is never
    # allowed to reach a spreadsheet as a formula. A leading apostrophe makes
    # it plain text.
    def self.safe(value)
      value.is_a?(String) && value.match?(FORMULA_TRIGGER) ? "'#{value}" : value
    end

    # Adds a Sync::Entry.
    def <<(entry)
      @entries << entry
      self
    end

    def size = @entries.size

    # A report holding only, or everything but, the people with these outcomes.
    def only(*outcomes) = self.class.new(@entries.select { |entry| outcomes.include?(entry.outcome) })
    def except(*outcomes) = self.class.new(@entries.reject { |entry| outcomes.include?(entry.outcome) })

    def to_csv
      CSV.generate do |csv|
        csv << HEADERS
        @entries.each { |entry| csv << row(entry).map { |value| self.class.safe(value) } }
      end
    end

    def write(path)
      File.write(path, BYTE_ORDER_MARK + to_csv)
    end

    private

    def row(entry)
      [
        ACTIONS.fetch(entry.outcome), REASONS.fetch(entry.outcome),
        *details(entry.person), *changes(entry.changes),
        entry.person.id, entry.contact&.id, contact_name(entry.contact), matched_on(entry)
      ]
    end

    # The person as Shelterluv has them: name, emails, phone, address, attributes.
    def details(person)
      [person.first_name, person.last_name, person.email || person.raw_email, list(person.secondary_emails),
       phone(person), *address(person.address), list(person.attributes)]
    end

    # Which of the person's emails found the Givebutter contact: a match on
    # the secondary one deserves a second look.
    def matched_on(entry)
      return nil if entry.matched_on.nil?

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

    def list(items)
      items.empty? ? nil : items.join(", ")
    end

    # The matched contact's name, so a shared email under another name stands out.
    def contact_name(contact)
      contact && [contact.first_name, contact.last_name].reject(&:empty?).join(" ")
    end
  end
end
