# frozen_string_literal: true

module Giveluv
  module Givebutter
    # Every Givebutter contact, findable by any of its email addresses. This
    # is what Shelterluv adopters are deduped against.
    class Directory
      attr_reader :size

      def initialize(contacts = [])
        @by_email = {}
        @size = 0
        contacts.each { |contact| add(contact) }
      end

      # When two contacts share an address, the first one seen keeps it.
      def add(contact)
        @size += 1
        contact.emails.each { |email| @by_email[email] ||= contact }
        self
      end
      alias << add

      def [](email)
        @by_email[Email.normalize(email)]
      end

      def include?(email) = !self[email].nil?
    end
  end
end
