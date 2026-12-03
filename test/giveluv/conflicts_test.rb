# frozen_string_literal: true

require "test_helper"

module Giveluv
  class ConflictsTest < Minitest::Test
    def test_builds_one_row_per_conflicting_entry_with_only_the_details_that_differ
      person = build_person(id: "24617235", phone: "+15305550100", address: build_address(unit: "Apt 4"))
      contact = build_contact(id: "501", first_name: "Chris", last_name: "Donor", phones: ["+15305550199"],
                              addresses: [build_givebutter_address(line1: "9 Elm St")])
      entries = [
        entry(person, contact, Changes.new(tags: [], emails: [], phone: :conflict, address: :present)),
        entry(person, contact, Changes.new(tags: [], emails: [], phone: :present, address: :conflict)),
        entry(person, contact, Changes.new(tags: [], emails: [], phone: :present, address: :present)),
        Sync::Entry.new(person: person, outcome: :invalid_email)
      ]

      rows = CSV.parse(Conflicts.from_entries(entries).to_csv)

      assert_equal Conflicts::HEADERS, rows.first
      assert_equal [["501", "Chris Donor", "pat@example.com", "Pat", "Adopter", "(530) 555-0100", "(530) 555-0199",
                     nil, nil, nil, nil, nil, "9 Elm St, Yreka, CA, 96097", "24617235", nil],
                    ["501", "Chris Donor", "pat@example.com", "Pat", "Adopter", nil, "(530) 555-0199",
                     "12 Main St", "Apt 4", "Yreka", "CA", "96097", "9 Elm St, Yreka, CA, 96097", "24617235", nil]],
                   rows.drop(1)
    end

    def test_a_nearly_duplicate_address_is_listed_with_a_note_saying_so
      person = build_person(id: "24617235", address: build_address)
      contact = build_contact(id: "501", addresses: [build_givebutter_address(line2: "Apt 4")])
      entries = [entry(person, contact, Changes.new(tags: [], emails: [], phone: :none, address: :near))]

      row = CSV.parse(Conflicts.from_entries(entries).to_csv, headers: true).first

      assert_equal "12 Main St", row["New street"]
      assert_equal "12 Main St, Apt 4, Yreka, CA, 96097", row["Givebutter address"]
      assert_equal Conflicts::NEAR_NOTE, row["Note"]
    end

    def test_a_contacts_several_phones_and_addresses_are_listed_together
      contact = build_contact(phones: ["+15305550199", "garbage"],
                              addresses: [build_givebutter_address(line2: "Apt 2"),
                                          build_givebutter_address(line1: "9 Elm St", zip: nil)])

      assert_equal "(530) 555-0199, garbage", Conflicts.phones(contact)
      assert_equal "12 Main St, Apt 2, Yreka, CA, 96097, 9 Elm St, Yreka, CA", Conflicts.addresses(contact)
      assert_nil Conflicts.phones(build_contact)
    end

    def test_a_line_break_inside_an_address_is_flattened_so_a_row_stays_on_one_line
      contact = build_contact(addresses: [build_givebutter_address(line1: "1934 S Old Stage Road\n9", zip: nil)])

      assert_equal "1934 S Old Stage Road 9, Yreka, CA", Conflicts.addresses(contact)
    end

    def test_reads_an_edited_report_back_dropping_blanks_and_the_formula_guard
      conflicts = Conflicts.new([Conflicts::Conflict.new(contact_id: "501", contact_name: "Chris Donor",
                                                         email: "pat@example.com", first_name: "Pat",
                                                         last_name: "Adopter", phone: "+44 20 7946 0958",
                                                         givebutter_phone: "(530) 555-0199", street: "12 Main St",
                                                         city: "Yreka", state: "CA", zip: "96097",
                                                         givebutter_address: "9 Elm St", source_id: "1")])
      Dir.mktmpdir("giveluv-conflicts") do |dir|
        path = File.join(dir, "conflicts.csv")
        conflicts.write(path)

        assert_includes File.read(path), "'+44 20 7946 0958"
        read = Conflicts.read(path).first

        assert_equal conflicts.first, read
        assert_predicate read, :phone?
        assert_predicate read, :address?
        assert_equal build_address, read.address
      end
    end

    def test_a_row_with_the_new_columns_blanked_has_nothing_to_apply
      table = Table.new([Conflicts::HEADERS, ["501", "Chris Donor", "pat@example.com", "Pat", "Adopter", "", "x",
                                              "", "", "", "", "", "y", "1", "ignored note"]])
      conflict = Conflicts.new(table.map { |row| Conflicts.from_row(row) }).first

      refute_predicate conflict, :phone?
      refute_predicate conflict, :address?
      assert_nil conflict.address
      assert_nil conflict.note
    end

    def test_a_report_missing_a_column_is_refused
      Dir.mktmpdir("giveluv-conflicts") do |dir|
        path = File.join(dir, "conflicts.csv")
        CSV.open(path, "w") { |csv| csv << ["Givebutter ID", "New phone"] << %w[1 x] }

        error = assert_raises(ExportError) { Conflicts.read(path) }

        assert_includes error.message, "conflicts.csv is missing the Givebutter name, Email, First name"
      end
    end

    private

    def entry(person, contact, changes)
      Sync::Entry.new(person: person, outcome: :updated, contact: contact, matched_on: person.email,
                      changes: changes)
    end
  end
end
