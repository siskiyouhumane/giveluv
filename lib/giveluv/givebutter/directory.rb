# frozen_string_literal: true

module Giveluv
  module Givebutter
    # Every Givebutter contact, findable by any of its email addresses. This
    # is what Shelterluv adopters are deduped against.
    class Directory
      include Enumerable

      def initialize(contacts = [])
        @by_email = {}
        @contacts = []
        contacts.each { |contact| add(contact) }
      end

      # When two contacts share an address, the first one seen keeps it.
      def add(contact)
        @contacts << contact
        contact.emails.each { |email| @by_email[email] ||= contact }
        self
      end
      alias << add

      def size = @contacts.size

      # Every contact, in the order Givebutter listed them.
      def each(&) = @contacts.each(&)

      def [](email)
        @by_email[Email.normalize(email)]
      end

      # The contact holding any of the person's emails, primary first, and
      # the email it was found under; or nil.
      def match(person)
        person.emails.each do |email|
          contact = @by_email[email]
          return [contact, email] if contact
        end
        nil
      end

      def include?(email) = !self[email].nil?
    end
  end
end
