# frozen_string_literal: true

require "csv"

module Giveluv
  module Givebutter
    # The contacts a sync would create, written as a CSV for Givebutter's
    # contact importer, so they can be reviewed, trimmed and uploaded by hand
    # instead of created through the API.
    #
    # Columns are named and ordered as in the template the Givebutter dashboard
    # offers for download (Contacts, Import, Download Import Template). An
    # address is written only when complete, since the importer drops a
    # partial one, and every row carries the subscription status the importer
    # requires alongside an email address: subscribed, as through the API.
    # Texting is left off, as it is through the API.
    class ImportFile
      OUTCOMES = %i[created].freeze

      HEADERS = [
        "First Name", "Last Name", "Primary Email", "Email Subscription Status",
        "Primary Phone Number", "Phone Subscription Status",
        "Address Line 1", "Address Line 2", "Address Subscription Status", "City", "State", "Zip Code", "Country",
        "Tags"
      ].freeze

      # The columns left out when only names and emails are wanted. The tags
      # stay: they are the person's attributes.
      DETAIL_HEADERS = [
        "Primary Phone Number", "Phone Subscription Status",
        "Address Line 1", "Address Line 2", "Address Subscription Status", "City", "State", "Zip Code", "Country"
      ].freeze

      ADDRESS_HEADERS = ["Address Line 1", "Address Line 2", "City", "State", "Zip Code", "Country",
                         "Address Subscription Status"].freeze

      # The template's own values for its yes/no columns.
      YES_NO = { true => "yes", false => "no" }.freeze

      attr_reader :headers

      # With `details: false`, phone numbers and addresses are left out, so
      # contacts can be loaded now and completed later.
      def initialize(entries, config:, details: true)
        @entries = entries.select { |entry| OUTCOMES.include?(entry.outcome) }
        @config = config
        @headers = details ? HEADERS : HEADERS - DETAIL_HEADERS
      end

      def size = @entries.size

      def to_csv
        CSV.generate do |csv|
          csv << headers
          @entries.each { |entry| csv << fields(entry).values_at(*headers) }
        end
      end

      # The template itself begins with a byte order mark, so one is safe here
      # and keeps accented names right when the file is opened in Excel.
      def write(path)
        File.write(path, Report::BYTE_ORDER_MARK + to_csv)
      end

      private

      def fields(entry)
        person = entry.person
        {
          "First Name" => Report.safe(person.first_name), "Last Name" => Report.safe(person.last_name),
          "Primary Email" => person.email, "Email Subscription Status" => YES_NO[true],
          "Primary Phone Number" => person.phone, "Phone Subscription Status" => person.phone && YES_NO[false],
          "Tags" => tags(entry).join(", ")
        }.merge(address(person.address))
      end

      # The tags the sync would set, as the template writes them.
      def tags(entry)
        entry.changes ? entry.changes.tags : []
      end

      def address(address)
        return ADDRESS_HEADERS.to_h { |header| [header, nil] } if address.nil? || !address.complete?

        values = [address.street, address.unit, address.city, address.state, address.zip].map { |v| Report.safe(v) }
        ADDRESS_HEADERS.zip([*values, @config.country, YES_NO[true]]).to_h
      end
    end
  end
end
