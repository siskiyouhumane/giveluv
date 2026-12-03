# frozen_string_literal: true

require "logger"

module Giveluv
  # Applies a reviewed conflict report: for each row, the phone number and
  # the address the reviewer left in it are added to the contact as its
  # primary ones, keeping the old, but only if the contact still holds what
  # the report said it did. A contact that has
  # changed since, a value that can't be used, and a contact Givebutter
  # rejects are all left as they are and written to a fresh conflict report,
  # with a note saying why and the contact's current details, so the
  # reviewer can look again and run `apply` on that file.
  class Resolve
    OUTCOMES = %i[applied remaining blank].freeze

    # Per detail: applied, held back because the contact changed, not usable
    # as written, or refused by Givebutter.
    DETAILS = %i[phone_applied phone_stale phone_unusable phone_rejected
                 address_applied address_stale address_unusable address_rejected notes_added notes_rejected].freeze

    # How each applied detail reads in the note left on the contact.
    DONE_WORDS = { phone: "added the phone number %s as the primary, keeping the old",
                   address: "added the address %s as the primary, keeping the old" }.freeze

    # The fields blanked in a held row for a detail that was applied.
    BLANKS = { phone: { phone: nil }, address: { street: nil, unit: nil, city: nil, state: nil, zip: nil } }.freeze

    Result = Data.define(:dry_run, :counts, :details, :remaining, :failures) do
      def success? = failures.empty?
      def rows = counts.values.sum
    end

    def initialize(conflicts:, givebutter:, config:, dry_run: false, logger: Logger.new(nil), clock: Time)
      @conflicts = conflicts
      @givebutter = givebutter
      @config = config
      @dry_run = dry_run
      @logger = logger
      @clock = clock
    end

    def call
      @counts = OUTCOMES.to_h { |outcome| [outcome, 0] }
      @details = DETAILS.to_h { |detail| [detail, 0] }
      @remaining = Conflicts.new
      @failures = []
      @conflicts.each { |conflict| resolve(conflict) }
      Result.new(dry_run: @dry_run, counts: @counts.freeze, details: @details.freeze, remaining: @remaining,
                 failures: @failures.freeze)
    end

    private

    def resolve(conflict)
      return tally(:blank, conflict) unless conflict.phone? || conflict.address?

      contact = fetch(conflict)
      obstacle = obstacle(conflict, contact)
      return hold(conflict, contact, {}, [obstacle]) if obstacle

      notes = apply_details(conflict, contact)
      notes.values.all?(&:nil?) ? tally(:applied, conflict) : hold(conflict, contact, notes, notes.values.compact)
    end

    # Applies the phone number and the address asked for, and notes what
    # went on. Per detail: nil when applied or not asked for, else why not.
    def apply_details(conflict, contact)
      names = contact.names_for_update(conflict.person)
      notes = { phone: apply_phone(conflict, contact, names), address: apply_address(conflict, contact, names) }
      note(conflict, contact, notes.select { |kind, reason| reason.nil? && conflict.public_send(:"#{kind}?") }.keys)
      notes
    end

    # Leaves a note in the contact's Givebutter timeline naming the details
    # applied, when any were. A note Givebutter refuses is a warning.
    def note(conflict, contact, applied)
      return if @dry_run || applied.empty? || !@config.notes?

      @givebutter.add_note(contact, note_text(conflict, applied))
      @details[:notes_added] += 1
    rescue *FATAL_API_ERRORS
      raise
    rescue Givebutter::APIError => e
      @details[:notes_rejected] += 1
      @logger.warn("note rejected: #{describe(conflict)}: #{e.message}")
    end

    def note_text(conflict, applied)
      values = { phone: Phone.display(Phone.normalize(conflict.phone)), address: address_text(conflict) }
      sentences = applied.map { |kind| format(DONE_WORDS.fetch(kind), values.fetch(kind)).sub(/\A[a-z]/, &:upcase) }
      "giveluv apply, #{@clock.now.getutc.strftime('%Y-%m-%d')}: #{sentences.join('. ')}. From a reviewed " \
        "conflict report#{"; source record #{conflict.source_id}" if conflict.source_id}."
    end

    def address_text(conflict)
      [conflict.street, conflict.unit, conflict.city, conflict.state, conflict.zip].compact.join(", ")
    end

    # Why the contact can't be touched at all, or nil.
    def obstacle(conflict, contact)
      return "No contact with this id in Givebutter" if contact.nil?
      return "The contact is a company" if contact.company?

      "The contact has no last name and the row has none either" if contact.names_for_update(conflict.person).nil?
    end

    def fetch(conflict)
      @givebutter.contact(conflict.contact_id)
    rescue Givebutter::NotFoundError
      nil
    end

    # Returns nil when the phone was applied or wasn't asked for, else why not.
    def apply_phone(conflict, contact, names)
      return nil unless conflict.phone?

      number = Phone.normalize(conflict.phone)
      return detail(:phone, :unusable, "The new phone number can't be read") if number.nil?
      return stale(:phone, "phone number") if Conflicts.phones(contact) != conflict.givebutter_phone

      write(:phone, conflict) { @givebutter.set_phone(contact, number, names: names) }
    end

    def apply_address(conflict, contact, names)
      return nil unless conflict.address?

      address = conflict.address
      return detail(:address, :unusable, "The new address needs a city, state or ZIP") if address.nil?
      return stale(:address, "address") if Conflicts.addresses(contact) != conflict.givebutter_address

      write(:address, conflict) do
        @givebutter.set_address(contact, address, names: names, country: @config.country)
      end
    end

    def stale(kind, what)
      detail(kind, :stale, "Givebutter's #{what} changed since the report; check the new value")
    end

    def write(kind, conflict)
      yield unless @dry_run
      detail(kind, :applied, nil)
    rescue *FATAL_API_ERRORS
      raise
    rescue Givebutter::APIError => e
      @failures << [conflict, e]
      detail(kind, :rejected, "Givebutter rejected the #{kind}: #{e.message}")
    end

    def detail(kind, what, note)
      @details[:"#{kind}_#{what}"] += 1
      note
    end

    # Holds a row back for another look: it goes to the remaining report
    # with the contact's current details and the reasons, minus whatever was
    # applied, so running `apply` on that file does only what is left.
    # `notes` has an entry per detail tried: nil when it was applied.
    def hold(conflict, contact, notes, reasons)
      applied = notes.select { |_, note| note.nil? }.keys
      blanks = BLANKS.values_at(*applied).reduce({}, :merge)
      kept = conflict.with(note: reasons.join("; "), **current(contact), **blanks)
      @remaining << kept
      @logger.warn("held: #{describe(conflict)}: #{kept.note}")
      @counts[:remaining] += 1
    end

    def current(contact)
      contact ? Conflicts.contact_fields(contact) : {}
    end

    def tally(outcome, conflict)
      @counts[outcome] += 1
      @logger.debug("#{outcome}: #{describe(conflict)}")
    end

    def describe(conflict)
      "#{conflict.email || conflict.contact_name} [Givebutter #{conflict.contact_id}]"
    end
  end
end
