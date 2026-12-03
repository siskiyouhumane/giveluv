# frozen_string_literal: true

require "csv"

module Giveluv
  # The phone numbers and addresses a sync found different from what the
  # matched Givebutter contact holds, as a CSV for a person to go through.
  # The same file, edited, is what `giveluv apply` reads back.
  #
  # One row per contact. The "New" columns hold what the source has and the
  # "Givebutter" columns what the contact holds now; a detail that agrees is
  # left blank, and so is one the reviewer doesn't want changed, since a
  # blank "New phone" or "New street" means leave that detail alone. The
  # reviewer can also correct a value before it is applied. The Givebutter
  # columns are how `apply` checks the contact hasn't changed since; the
  # Note column is where it says why a row wasn't applied.
  class Conflicts
    include Enumerable

    HEADERS = [
      "Givebutter ID", "Givebutter name", "Email", "First name", "Last name",
      "New phone", "Givebutter phone",
      "New street", "New unit", "New city", "New state", "New ZIP", "Givebutter address",
      "Source ID", "Note"
    ].freeze

    # One contact and the details in question. `phone` and the address parts
    # are what to apply, as the source or the reviewer wrote them; the
    # `givebutter_*` strings are the contact's details as written by
    # `phones` and `addresses` below.
    Conflict = Data.define(:contact_id, :contact_name, :email, :first_name, :last_name, :phone, :givebutter_phone,
                           :street, :unit, :city, :state, :zip, :givebutter_address, :source_id, :note) do
      def initialize(contact_id:, contact_name: nil, email: nil, first_name: "", last_name: "", phone: nil,
                     givebutter_phone: nil, street: nil, unit: nil, city: nil, state: nil, zip: nil,
                     givebutter_address: nil, source_id: nil, note: nil)
        super
      end

      def phone? = !phone.nil?
      def address? = !street.nil?

      # The address to apply, or nil when there isn't one.
      def address
        Address.from_api("Street" => street, "Apartment" => unit, "City" => city, "State" => state,
                         "Zip" => zip)
      end

      # Who the names in the row belong to, for a contact that lacks a name.
      def person
        Person.new(id: source_id.to_s, first_name: first_name.to_s, last_name: last_name.to_s)
      end
    end

    # The conflicts among a sync's entries: one per entry whose changes hold
    # a :conflict, carrying only the details that conflict.
    def self.from_entries(entries)
      new(entries.select { |entry| entry.changes&.conflict? }.map { |entry| conflict(entry) })
    end

    # The note on a row whose address is nearly one the contact has already.
    NEAR_NOTE = "Nearly the same as an address the contact has; delete this row unless the new one is a correction"

    def self.conflict(entry)
      person = entry.person
      address = entry.changes.address
      Conflict.new(email: person.email, first_name: person.first_name, last_name: person.last_name,
                   source_id: person.id, phone: entry.changes.phone == :conflict ? Phone.display(person.phone) : nil,
                   **address_fields(%i[conflict near].include?(address) ? person.address : nil),
                   note: address == :near ? NEAR_NOTE : nil, **contact_fields(entry.contact))
    end

    def self.address_fields(address)
      { street: address&.street, unit: address&.unit, city: address&.city, state: address&.state, zip: address&.zip }
    end

    # The contact's id, name and details as they stand.
    def self.contact_fields(contact)
      { contact_id: contact.id, contact_name: [contact.first_name, contact.last_name].reject(&:empty?).join(" "),
        givebutter_phone: phones(contact), givebutter_address: addresses(contact) }
    end

    # A contact's phone numbers in one string, readably; the same text is
    # compared later to see whether they changed.
    def self.phones(contact)
      list(contact.phones.map { |phone| Phone.display(Phone.normalize(phone) || phone) })
    end

    # A contact's addresses in one string, each as its parts joined by commas.
    def self.addresses(contact)
      list(contact.addresses.map { |a| [a.line1, a.line2, a.city, a.state, a.zip].compact.join(", ") })
    end

    # Line breaks inside a value, which Givebutter lets into an address, are
    # squeezed to spaces so every row of the report is one line in an editor.
    def self.list(items)
      items.empty? ? nil : items.join(", ").gsub(/\s*[\r\n]+\s*/, " ")
    end

    REQUIRED = Columns.new("conflict report (as giveluv writes it)", required: HEADERS - ["Note"], optional: ["Note"])

    # Reads a conflict report back, however edited. A leading apostrophe,
    # which `write` puts before a value a spreadsheet might take for a
    # formula, is dropped.
    def self.read(path)
      table = REQUIRED.check!(Table.load(path))
      new(table.map { |row| from_row(row) })
    end

    # The report's columns, in order, and the Conflict fields they hold.
    COLUMNS = %i[contact_id contact_name email first_name last_name phone givebutter_phone
                 street unit city state zip givebutter_address source_id note].freeze

    def self.from_row(row)
      fields = COLUMNS.zip(HEADERS).to_h { |field, header| [field, Report.unsafe(row[header])] }
      Conflict.new(**fields.except(:note), first_name: fields[:first_name].to_s, last_name: fields[:last_name].to_s)
    end

    def initialize(conflicts = [])
      @conflicts = conflicts.dup
    end

    def <<(conflict)
      @conflicts << conflict
      self
    end

    def each(&) = @conflicts.each(&)
    def size = @conflicts.size
    def empty? = @conflicts.empty?

    def to_csv
      CSV.generate do |csv|
        csv << HEADERS
        @conflicts.each { |conflict| csv << row(conflict).map { |value| Report.safe(value) } }
      end
    end

    def write(path)
      File.write(path, Report::BYTE_ORDER_MARK + to_csv)
    end

    private

    def row(conflict)
      conflict.to_h.values_at(*COLUMNS)
    end
  end
end
