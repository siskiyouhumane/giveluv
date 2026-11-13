# frozen_string_literal: true

require "test_helper"

module Giveluv
  module Givebutter
    class ImportFileTest < Minitest::Test
      # Downloaded from the Givebutter dashboard: Contacts, Import, Download Import Template.
      TEMPLATE = File.expand_path("../../fixtures/givebutter/contacts-import-template.csv", __dir__)

      def setup
        @config = Config.new
      end

      def test_every_column_is_one_the_import_template_names
        template = CSV.read(TEMPLATE, headers: true, encoding: "bom|utf-8")

        assert_empty ImportFile::HEADERS - template.headers
        assert_equal ImportFile::HEADERS, rows(import_file([])).first
      end

      def test_a_recent_adopter_is_a_subscribed_tagged_contact_with_phone_and_address
        person = build_person(id: "SISK-P-7", email: "pat@example.com", phone: "+15305550100",
                              address: build_address(unit: "Apt 4"))

        row = rows(import_file([entry(person, :created_active)])).last

        assert_equal ["Pat", "Adopter", "pat@example.com", "yes", "+15305550100", "no",
                      "12 Main St", "Apt 4", "yes", "Yreka", "CA", "96097", "US", "giveluv"], row
      end

      def test_an_old_adopter_is_unsubscribed_from_email_and_mail_and_carries_the_same_tag
        person = build_person(address: build_address)

        row = rows(import_file([entry(person, :created_inactive)])).last

        assert_equal %w[no no giveluv], row.values_at(3, 8, 13)
      end

      def test_configured_tag_and_country_are_used
        @config = Config.new({ "tag" => "Adopter", "country" => "CA" })
        person = build_person(address: build_address)

        row = rows(import_file([entry(person, :created_active)])).last

        assert_equal %w[CA Adopter], row.values_at(12, 13)
      end

      def test_without_a_phone_or_address_those_columns_are_blank
        row = rows(import_file([entry(build_person, :created_active)])).last

        assert_equal Array.new(9), row[4, 9]
      end

      def test_only_contacts_the_sync_would_create_are_included
        entries = Sync::OUTCOMES.map { |outcome| entry(build_person(id: outcome.to_s), outcome) }

        file = import_file(entries)

        assert_equal 2, file.size
        assert_equal(%w[yes no], rows(file).drop(1).map { |row| row[3] })
      end

      def test_emails_only_leaves_out_phone_and_address_columns_but_keeps_the_tag
        person = build_person(id: "7", phone: "+15305550100", address: build_address)

        file = ImportFile.new([entry(person, :created_active)], config: @config, details: false)

        assert_equal ["First Name", "Last Name", "Primary Email", "Email Subscription Status", "Tags"], file.headers
        assert_equal [["Pat", "Adopter", "pat@example.com", "yes", "giveluv"]], rows(file).drop(1)
      end

      def test_typed_values_are_formula_proofed_but_the_phone_is_not
        person = build_person(first_name: "=cmd", phone: "+15305550100", address: build_address(street: "-1 Main St"))

        row = rows(import_file([entry(person, :created_active)])).last

        assert_equal ["'=cmd", "+15305550100", "'-1 Main St"], row.values_at(0, 4, 6)
      end

      def test_write_starts_with_a_byte_order_mark_like_the_template
        Dir.mktmpdir do |dir|
          path = File.join(dir, "import.csv")

          file.write(path)

          assert_equal Report::BYTE_ORDER_MARK + file.to_csv, File.read(path, encoding: "UTF-8")
          assert File.read(TEMPLATE, encoding: "UTF-8").start_with?(Report::BYTE_ORDER_MARK)
        end
      end

      private

      def file
        import_file([entry(build_person, :created_active)])
      end

      def import_file(entries)
        ImportFile.new(entries, config: @config)
      end

      def entry(person, outcome)
        Sync::Entry.new(person: person, outcome: outcome, contact: nil)
      end

      def rows(file)
        CSV.parse(file.to_csv)
      end
    end
  end
end
