# frozen_string_literal: true

require "logger"

module Giveluv
  # One sync run: read people from Shelterluv, decide what each one needs,
  # and apply it to Givebutter.
  #
  # A `:full` sync reads every person. An `:incremental` sync reads those
  # added, or who adopted, since the previous sync began (minus a day of
  # overlap). Either way, each person lands in exactly one of OUTCOMES.
  #
  # A person none of whose emails Givebutter knows is created, subscribed and
  # tagged with their attributes. One whose primary or secondary email
  # matches an existing contact has the blanks on that contact filled: the
  # tags it lacks, a phone number if it has none, an address if it has none.
  # Whatever the contact already holds is taken as correct and left alone,
  # and its subscriptions are never touched, so someone who unsubscribes
  # stays unsubscribed.
  class Sync
    MODES = %i[full incremental].freeze

    OUTCOMES = %i[created updated existing excluded invalid_email duplicate no_name failed].freeze

    # Incremental syncs reach back this far past the last run, so a record
    # written while that run was in flight isn't missed.
    OVERLAP = 24 * 60 * 60

    # Givebutter's limit on the length of a tag.
    TAG_LENGTH = 64

    # What happened to the tags, emails, phone numbers and addresses of the
    # contacts touched. These are tallied apart from OUTCOMES: a rejected
    # phone number doesn't change the fact that the contact was created.
    DETAILS = %i[tags_added tags_rejected emails_added phone_added phone_present phone_rejected phone_unusable
                 address_added address_present address_rejected].freeze

    Failure = Data.define(:person, :error)

    # One person and what the sync decided: handed to the report, if any.
    # `contact` is the Givebutter contact one of the person's emails matched
    # and `matched_on` that email; `changes` (a Giveluv::Changes) is nil when
    # the person was skipped.
    Entry = Data.define(:person, :outcome, :contact, :matched_on, :changes) do
      def initialize(person:, outcome:, contact: nil, matched_on: nil, changes: nil)
        super
      end
    end

    Result = Data.define(:mode, :dry_run, :since, :givebutter_contacts, :counts, :details, :failures) do
      def success? = failures.empty?
      def people = counts.values.sum
    end

    def initialize(shelterluv:, givebutter:, store:, config:, mode:, exclusions: Exclusions.new,
                   dry_run: false, report: nil, logger: Logger.new(nil), clock: Time)
      raise ArgumentError, "mode must be one of #{MODES.join(', ')}" unless MODES.include?(mode)

      @shelterluv = shelterluv
      @givebutter = givebutter
      @store = store
      @config = config
      @exclusions = exclusions
      @mode = mode
      @dry_run = dry_run
      @report = report
      @logger = logger
      @clock = clock
    end

    def call
      prepare
      # Shelterluv is read first and whole: it is quick, and a refused key
      # should fail before Givebutter's long listing starts.
      people = each_person.to_a
      @directory = Givebutter::Directory.new(@givebutter.contacts)
      people.each { |person| tally(person, *outcome_for(person)) }
      record_run unless @dry_run
      result
    end

    private

    def prepare
      @started_at = @clock.now
      @since = watermark
      @seen = Set.new
      @counts = OUTCOMES.to_h { |outcome| [outcome, 0] }
      @details = DETAILS.to_h { |detail| [detail, 0] }
      @failures = []
    end

    def watermark
      return nil if @mode == :full

      last = @store.last_sync_started_at
      raise NoPreviousSyncError if last.nil?

      last - OVERLAP
    end

    # A full sync reads everyone. An incremental one reads the people added
    # since the watermark and the people who adopted since it, because an
    # adoption doesn't change when a person was added.
    def each_person(&)
      return to_enum(:each_person) unless block_given?
      return @shelterluv.people.each(&) if @since.nil?

      ids = Set.new
      [@shelterluv.people(since: @since), @shelterluv.adopters(since: @since)].each do |list|
        list.each { |person| yield person if ids.add?(person.id) }
      end
    end

    def outcome_for(person)
      return [:invalid_email] if person.email.nil?
      return [:excluded] if person.emails.any? { |email| @exclusions.include?(email) }
      return [:no_name] unless person.named?
      return [:duplicate] if @seen.include?(person.email)

      apply(person)
    rescue AuthenticationError, RetriesExhaustedError
      raise # nothing after this would succeed either
    rescue APIError => e
      @failures << Failure.new(person: person, error: e)
      [:failed]
    end

    # The person's emails that neither Givebutter nor an earlier person in
    # this run has are the ones a contact can take without colliding with
    # another contact.
    def apply(person)
      contact, matched_on = @directory.match(person)
      fresh = person.emails.reject { |email| @seen.include?(email) || @directory.include?(email) }
      @seen.merge(person.emails)
      outcome, changes = contact.nil? ? create(person, fresh - [person.email]) : update(person, contact, fresh)
      [outcome, changes, matched_on]
    end

    def create(person, emails)
      changes = Changes.plan(person, nil, tags: tags_for(person), emails: emails)
      contact = @givebutter.create_contact(person, tags: changes.tags, emails: changes.emails) unless @dry_run
      @details[:emails_added] += changes.emails.size
      add_details(changes, person, contact, texting_off: true)
      [:created, changes]
    end

    # An existing contact has its blanks filled; nothing about its
    # subscriptions is sent.
    def update(person, contact, emails)
      changes = Changes.plan(person, contact, tags: tags_for(person), emails: emails)
      add_detail(:tags, person) { @givebutter.add_tags(contact, changes.tags) } unless changes.tags.empty?
      add_details(changes, person, contact, texting_off: false)
      [changes.any? ? :updated : :existing, changes]
    end

    # The person's attributes, trimmed to what Givebutter accepts and without
    # repeats.
    def tags_for(person)
      attributes = person.attributes.reject { |name| @config.ignored_attribute?(name) }
      attributes.map { |tag| tag.strip[0, TAG_LENGTH] }.reject(&:empty?).uniq(&:downcase)
    end

    # The phone number and the address each go in their own request, so
    # Givebutter rejecting one costs only that detail. Both need a name to
    # send; a contact that can't supply a last name gets neither.
    def add_details(changes, person, contact, texting_off:)
      names = contact&.names_for_update(person)
      nameless = !contact.nil? && names.nil?
      detail(:phone, changes.phone, person, nameless) do
        @givebutter.add_phone(contact, person.phone, names: names, texting_off: texting_off)
      end
      detail(:address, changes.address, person, nameless) do
        @givebutter.add_address(contact, person.address, names: names, country: @config.country)
      end
    end

    def detail(kind, change, person, nameless, &)
      return reject(kind, person, "the contact has no last name and Shelterluv has none either") if nameless &&
                                                                                                    change == :add

      case change
      when :add then add_detail(kind, person, &)
      when :present, :unusable then @details[:"#{kind}_#{change}"] += 1
      end
    end

    def reject(kind, person, reason)
      @details[:"#{kind}_rejected"] += 1
      @logger.warn("#{kind} rejected: #{describe(person)}: #{reason}")
    end

    def add_detail(kind, person)
      yield unless @dry_run
      @details[:"#{kind}_added"] += 1
    rescue AuthenticationError, RetriesExhaustedError
      raise
    rescue APIError => e
      reject(kind, person, e.message)
    end

    def tally(person, outcome, changes = nil, matched_on = nil)
      @counts[outcome] += 1
      if @report
        contact, matched_on = @directory.match(person) if matched_on.nil? && !person.email.nil?
        @report << Entry.new(person: person, outcome: outcome, contact: contact || @directory[matched_on],
                             matched_on: matched_on, changes: changes)
      end
      if outcome == :failed
        @logger.warn("failed: #{describe(person)}: #{@failures.last.error.message}")
      else
        @logger.debug("#{outcome}: #{describe(person)}")
      end
    end

    def describe(person)
      "#{person.email || '(no usable email)'} [Shelterluv #{person.id}]"
    end

    def record_run
      @store.record_run(mode: @mode, started_at: @started_at, finished_at: @clock.now, counts: @counts)
    end

    def result
      Result.new(mode: @mode, dry_run: @dry_run, since: @since, givebutter_contacts: @directory.size,
                 counts: @counts.dup.freeze, details: @details.dup.freeze, failures: @failures.dup.freeze)
    end
  end
end
