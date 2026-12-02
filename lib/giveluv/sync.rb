# frozen_string_literal: true

require "logger"

module Giveluv
  # One sync run: read people from a source, decide what each one needs,
  # and apply it to Givebutter.
  #
  # A `:full` sync reads every person in Shelterluv. An `:incremental` sync
  # reads those added, or who adopted, since the previous sync began (minus
  # a day of overlap). An `:import` reads everyone in a file of donors, such
  # as a Mightycause export, and doesn't move the incremental watermark.
  # Either way, each person lands in exactly one of OUTCOMES.
  #
  # A person none of whose emails Givebutter knows is created, subscribed and
  # tagged with their attributes. One whose primary or secondary email
  # matches an existing contact has the blanks on that contact filled: the
  # tags it lacks, a phone number if it has none, an address if it has none.
  # Whatever the contact already holds is taken as correct and left alone,
  # and its subscriptions are never touched, so someone who unsubscribes
  # stays unsubscribed. A contact holding a different phone number or
  # address from the person's is listed in the result's `conflicts`, for a
  # person to settle.
  #
  # A person carrying a gift, as every row of a donor file does, has it
  # recorded as a transaction on their contact, new or matched, unless
  # Givebutter holds a transaction with the gift's id already. Gifts land in
  # GIFTS, tallied apart from the person's outcome.
  class Sync
    MODES = %i[full incremental import].freeze

    OUTCOMES = %i[created updated existing excluded invalid_email duplicate no_name failed].freeze

    # Incremental syncs reach back this far past the last run, so a record
    # written while that run was in flight isn't missed.
    OVERLAP = 24 * 60 * 60

    # Givebutter's limit on the length of a tag.
    TAG_LENGTH = 64

    # What happened to the tags, emails, phone numbers and addresses of the
    # contacts touched. These are tallied apart from OUTCOMES: a rejected
    # phone number doesn't change the fact that the contact was created.
    DETAILS = %i[tags_added tags_rejected emails_added phone_added phone_present phone_conflict phone_rejected
                 phone_unusable address_added address_present address_conflict address_near
                 address_rejected].freeze

    # How a person's id is labelled in the log: a Shelterluv id, or the
    # tracking number of a donation in an imported file.
    ID_LABELS = { full: "Shelterluv", incremental: "Shelterluv", import: "tracking #" }.freeze

    # What became of a person's gift: recorded, there already, not recorded
    # for want of a contact (the person was skipped or failed), refunded in
    # the file, or refused by Givebutter.
    GIFTS = %i[recorded gift_present gift_unattached gift_refunded gift_rejected].freeze

    # The outcomes that leave the person with a contact to record a gift on.
    WITH_CONTACT = %i[created updated existing duplicate].freeze

    # How each gift outcome reads in the log.
    GIFT_WORDS = { recorded: "gift recorded", gift_present: "gift already in Givebutter",
                   gift_unattached: "gift not recorded, no contact", gift_refunded: "gift refunded, not recorded",
                   gift_rejected: "gift rejected" }.freeze

    # How each person outcome reads in the log, where it isn't the outcome's own name.
    OUTCOME_WORDS = { duplicate: "repeat row, person counted earlier" }.freeze

    NO_CAMPAIGN = "Gifts need a Givebutter campaign to go under. Pass --campaign CODE, or set campaign in the " \
                  "config file. (Campaign codes are listed under Campaigns in the Givebutter dashboard.)"

    Failure = Data.define(:person, :error)

    # One person and what the sync decided: handed to the report, if any.
    # `contact` is the Givebutter contact one of the person's emails matched
    # and `matched_on` that email; `changes` (a Giveluv::Changes) is nil when
    # the person was skipped; `gift` is one of GIFTS, or nil without a gift.
    Entry = Data.define(:person, :outcome, :contact, :matched_on, :changes, :gift) do
      def initialize(person:, outcome:, contact: nil, matched_on: nil, changes: nil, gift: nil)
        super
      end
    end

    # `conflicts` are the entries whose contact holds a different phone
    # number or address from the person's; `gifts` tallies GIFTS.
    # `gift_total` is the sum of the gifts recorded.
    Result = Data.define(:mode, :dry_run, :since, :givebutter_contacts, :counts, :details, :failures,
                         :conflicts, :gifts, :gift_total) do
      def success? = failures.empty?
      def people = counts.values.sum
      def gifts? = gifts.values.sum.positive?
    end

    # `source` is the Shelterluv client, a Shelterluv export or a donor file:
    # anything that answers `people(since:)`. With `gifts: false`, the gifts
    # people carry are left unrecorded; otherwise they go under the campaign
    # whose code is `campaign`, which Givebutter requires.
    def initialize(source:, givebutter:, store:, config:, mode:, exclusions: Exclusions.new, gifts: true,
                   campaign: config.campaign, dry_run: false, report: nil, logger: Logger.new(nil), clock: Time)
      raise ArgumentError, "mode must be one of #{MODES.join(', ')}" unless MODES.include?(mode)

      @source = source
      @gifts = gifts
      @campaign = campaign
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
      # The source is read first and whole: it is quick, and a refused
      # Shelterluv key should fail before Givebutter's long listing starts.
      people = each_person.to_a
      raise ConfigError, NO_CAMPAIGN if @gifts && @campaign.nil? && people.any?(&:gift)

      @directory = Givebutter::Directory.new(@givebutter.contacts)
      people.each { |person| process(person) }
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
      @conflicts = []
      @gift_counts = GIFTS.to_h { |gift| [gift, 0] }
      @gift_total = 0.0
      @created = {}
    end

    def process(person)
      outcome, changes, matched_on = outcome_for(person)
      gift = record_gift(person, outcome)
      tally(person, outcome, changes, matched_on, gift)
    end

    def watermark
      return nil unless @mode == :incremental

      last = @store.last_sync_started_at
      raise NoPreviousSyncError if last.nil?

      last - OVERLAP
    end

    # A full sync reads everyone. An incremental one reads the people added
    # since the watermark and the people who adopted since it, because an
    # adoption doesn't change when a person was added.
    def each_person(&)
      return to_enum(:each_person) unless block_given?
      return @source.people.each(&) if @since.nil?

      ids = Set.new
      [@source.people(since: @since), @source.adopters(since: @since)].each do |list|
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
      @created[person.email] = contact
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
      if changes.conflict?
        @conflicts << Entry.new(person: person, outcome: :updated, contact: contact, changes: changes)
      end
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
        @givebutter.set_phone(contact, person.phone, names: names, texting_off: texting_off)
      end
      detail(:address, changes.address, person, nameless) do
        @givebutter.set_address(contact, person.address, names: names, country: @config.country)
      end
    end

    def detail(kind, change, person, nameless, &)
      return reject(kind, person, "the contact has no last name and the source has none either") if nameless &&
                                                                                                    change == :add

      case change
      when :add then add_detail(kind, person, &)
      when :present, :conflict, :near, :unusable then @details[:"#{kind}_#{change}"] += 1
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

    # -- gifts -------------------------------------------------------------

    # Records the person's gift on their contact, which is the one an email
    # matched or the one just created (or, on a dry run, about to be), and
    # says what became of it. A gift Givebutter has already, by id, is left.
    def record_gift(person, outcome)
      return nil if person.gift.nil? || !@gifts

      obstacle = gift_obstacle(person, outcome)
      return gift_outcome(obstacle, person) if obstacle

      @givebutter.create_transaction(contact_for(person), person.gift, campaign: @campaign) unless @dry_run
      gift_outcome(:recorded, person)
    rescue AuthenticationError, RetriesExhaustedError
      raise
    rescue APIError => e
      @logger.warn("gift rejected: #{describe(person)}: #{e.message}")
      gift_outcome(:gift_rejected, person)
    end

    # Why the gift can't be recorded, or nil when it can. A gift Givebutter
    # holds already is added to `recorded` here, so a repeat in the file is
    # caught too.
    def gift_obstacle(person, outcome)
      return :gift_refunded if person.gift.refunded?
      return :gift_unattached unless WITH_CONTACT.include?(outcome) && contact_known?(person)

      :gift_present unless recorded.add?(person.gift.id)
    end

    def contact_for(person)
      @directory.match(person)&.first || @created[person.email]
    end

    # Whether the person has a contact, or will have once a dry run is real.
    def contact_known?(person)
      !contact_for(person).nil? || @created.key?(person.email)
    end

    # The ids of the gifts Givebutter holds already, read from its
    # transactions the first time a gift needs recording.
    def recorded
      @recorded ||= @givebutter.transactions.filter_map { |transaction| Gifts.id_in(transaction["internal_note"]) }
                               .to_set
    end

    def gift_outcome(outcome, person)
      @gift_counts[outcome] += 1
      @gift_total += person.gift.amount if outcome == :recorded
      @logger.debug("#{GIFT_WORDS.fetch(outcome)}: #{describe(person)}: #{person.gift.amount_text} " \
                    "on #{person.gift.at.strftime('%Y-%m-%d')}")
      outcome
    end

    def tally(person, outcome, changes = nil, matched_on = nil, gift = nil)
      @counts[outcome] += 1
      if @report
        contact, matched_on = @directory.match(person) if matched_on.nil? && !person.email.nil?
        @report << Entry.new(person: person, outcome: outcome, contact: contact || @directory[matched_on],
                             matched_on: matched_on, changes: changes, gift: gift)
      end
      if outcome == :failed
        @logger.warn("failed: #{describe(person)}: #{@failures.last.error.message}")
      else
        @logger.debug("#{OUTCOME_WORDS.fetch(outcome, outcome)}: #{describe(person)}")
      end
    end

    def describe(person)
      "#{person.email || '(no usable email)'} [#{ID_LABELS.fetch(@mode)} #{person.id}]"
    end

    def record_run
      @store.record_run(mode: @mode, started_at: @started_at, finished_at: @clock.now, counts: @counts)
    end

    def result
      Result.new(mode: @mode, dry_run: @dry_run, since: @since, givebutter_contacts: @directory.size,
                 counts: @counts.dup.freeze, details: @details.dup.freeze, failures: @failures.dup.freeze,
                 conflicts: @conflicts.dup.freeze, gifts: @gift_counts.dup.freeze, gift_total: @gift_total)
    end
  end
end
