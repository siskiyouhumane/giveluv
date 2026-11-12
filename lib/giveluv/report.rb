# frozen_string_literal: true

require "csv"

module Giveluv
  # A spreadsheet of what a sync would do, one row per Shelterluv adopter,
  # written for someone reviewing the changes before they are made.
  class Report
    HEADERS = [
      "Action", "Reason", "First name", "Last name", "Email", "Phone",
      "Street", "Unit", "City", "State", "ZIP", "Shelterluv ID", "Givebutter ID"
    ].freeze

    ACTIONS = {
      created_active: "Create, subscribed",
      created_inactive: "Create, unsubscribed",
      activated: "Re-subscribe",
      existing: "Skip",
      excluded: "Skip",
      invalid_email: "Skip",
      duplicate: "Skip",
      failed: "Failed"
    }.freeze

    REASONS = {
      created_active: "Adopted in the last {months} months",
      created_inactive: "Last adopted more than {months} months ago",
      activated: "Created unsubscribed earlier; adopted in the last {months} months",
      existing: "Already in Givebutter",
      excluded: "On the exclusion list",
      invalid_email: "No usable email address",
      duplicate: "Same email as an earlier adopter in this list",
      failed: "Givebutter rejected the contact"
    }.freeze

    # Excel and friends treat a cell starting with one of these as a formula.
    FORMULA_TRIGGER = /\A[=+\-@\t\r]/

    # Tells Excel the file is UTF-8, so accented names survive.
    BYTE_ORDER_MARK = "﻿"

    attr_reader :months

    def initialize(months:)
      @months = months
      @entries = []
    end

    # Adds a Sync::Entry.
    def <<(entry)
      @entries << entry
      self
    end

    def size = @entries.size

    def to_csv
      CSV.generate do |csv|
        csv << HEADERS
        @entries.each { |entry| csv << row(entry).map { |value| safe(value) } }
      end
    end

    def write(path)
      File.write(path, BYTE_ORDER_MARK + to_csv)
    end

    private

    def row(entry)
      person = entry.person
      [
        ACTIONS.fetch(entry.outcome), reason(entry.outcome),
        person.first_name, person.last_name, person.email || person.raw_email, phone(person),
        *address(person.address), person.id, entry.contact&.id
      ]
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

    def reason(outcome)
      REASONS.fetch(outcome).sub("{months}", months.to_s)
    end

    # Adopters type their own details into applications, so a value is never
    # allowed to reach a spreadsheet as a formula. A leading apostrophe makes
    # it plain text.
    def safe(value)
      value.is_a?(String) && value.match?(FORMULA_TRIGGER) ? "'#{value}" : value
    end
  end
end
