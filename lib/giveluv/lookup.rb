# frozen_string_literal: true

module Giveluv
  # The Givebutter contacts holding particular email addresses, asked for by
  # email rather than listed whole. It answers what Directory answers, so a
  # run with a few people, an incremental sync, can dedupe them without
  # reading every contact in the account. Givebutter's email filter takes a
  # list and matches a contact's additional addresses too, so one request
  # looks up BATCH people.
  #
  # Only contacts carrying the email are kept; a company matched through
  # its point of contact's email, which the filter doesn't reach, is the
  # one kind of match a full listing finds and this doesn't.
  class Lookup
    include Enumerable

    BATCH = 50

    def initialize(givebutter)
      @givebutter = givebutter
      @by_email = {}
      @contacts = {}
      @asked = Set.new
    end

    # Looks up every address not asked about yet, BATCH at a time.
    def prefetch(emails)
      wanted = emails.filter_map { |email| Email.normalize(email) }.uniq.reject { |email| @asked.include?(email) }
      wanted.each_slice(BATCH) { |batch| fetch(batch) }
      self
    end

    # The contact holding the address, looked up now if need be; or nil.
    def [](email)
      normalized = Email.normalize(email)
      return nil if normalized.nil?

      prefetch([normalized])
      @by_email[normalized]
    end

    # The contact holding any of the person's emails, primary first, and
    # the email it was found under; or nil.
    def match(person)
      prefetch(person.emails)
      person.emails.each do |email|
        contact = @by_email[email]
        return [contact, email] if contact
      end
      nil
    end

    def include?(email) = !self[email].nil?

    # The contacts found so far, in the order they were found.
    def each(&) = @contacts.each_value(&)
    def size = @contacts.size

    private

    def fetch(batch)
      @asked.merge(batch)
      @givebutter.contacts_with_emails(batch).each { |contact| add(contact) }
    end

    # When two contacts share an address, the first one seen keeps it.
    def add(contact)
      @contacts[contact.id] ||= contact
      contact.emails.each { |email| @by_email[email] ||= contact }
    end
  end
end
