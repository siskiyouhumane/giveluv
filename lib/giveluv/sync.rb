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
  # A person with no email is still loaded when they carry a gift, so the
  # gift has a contact to go on: a check comes with a name and perhaps an
  # address, seldom an email. Such a person is matched by name to a
  # contact that shares their phone number or address, or that has no
  # email either; see Directory. Shelterluv people carry no gifts, so a
  # sync never creates a contact without an email.
  #
  # A person carrying a gift, as every row of a donor file does, has it
  # recorded as a transaction on their contact, new or matched, unless
  # Givebutter holds a transaction with the gift's id already. Gifts land in
  # GIFTS, tallied apart from the person's outcome.
  class Sync
    MODES = %i[full incremental import].freeze

    OUTCOMES = %i[created updated existing excluded invalid_email anonymous duplicate no_name failed].freeze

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
                 address_rejected notes_added notes_rejected].freeze

    # How each kind of run is named in the note left on a contact.
    RUN_WORDS = { full: "full sync", incremental: "incremental sync", import: "import" }.freeze

    # How the details added to a contact read in the note.
    DONE_WORDS = { phone: "added a phone number", address: "added an address" }.freeze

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
    # `gift_total` is the sum of the gifts recorded. `lookup` says whether
    # the contacts were looked up by email rather than listed, in which
    # case `givebutter_contacts` counts only those found.
    Result = Data.define(:mode, :dry_run, :since, :lookup, :givebutter_contacts, :counts, :details, :failures,
                         :conflicts, :gifts, :gift_total) do
      def success? = failures.empty?
      def people = counts.values.sum
      def gifts? = gifts.values.sum.positive?
    end

    # `source` is the Shelterluv API, a Shelterluv export or a donor file:
    # anything that answers `people(since:)`; `origin` names it for the
    # notes left on contacts. With `gifts: false`, the gifts people carry
    # are left unrecorded; otherwise they go under the campaign whose code
    # is `campaign`, which Givebutter requires. With `lookup`, the people's
    # emails are looked up in Givebutter instead of every contact being
    # listed, which suits a run with few people.
    def initialize(source:, givebutter:, store:, config:, mode:, origin: "Shelterluv", exclusions: Exclusions.new,
                   gifts: true, campaign: config.campaign, lookup: false, dry_run: false, report: nil,
                   logger: Logger.new(nil), clock: Time)
      raise ArgumentError, "mode must be one of #{MODES.join(', ')}" unless MODES.include?(mode)

      @source = source
      @origin = origin
      @lookup = lookup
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

      @directory = directory_for(people)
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
      @recorded = {}
      @recorded_now = Set.new
    end

    # Every contact in the account, or, for a lookup, the contacts holding
    # the people's emails, fetched a batch at a time.
    def directory_for(people)
      return Directory.new(@givebutter.contacts) unless @lookup

      Lookup.new(@givebutter).prefetch(people.flat_map(&:emails))
    end

    def process(person)
      @done = []
      outcome, changes, matched_on, contact = outcome_for(person)
      gift = record_gift(person, outcome)
      note(person)
      tally(person, outcome, changes: changes, matched_on: matched_on, gift: gift, contact: contact)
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
      skipped = skip_reason(person)
      return [skipped] if skipped

      apply(person)
    rescue *FATAL_API_ERRORS
      raise # nothing after this would succeed either
    rescue Givebutter::APIError => e
      @failures << Failure.new(person: person, error: e)
      [:failed]
    end

    # Why the person is left alone without Givebutter being asked, or nil.
    def skip_reason(person)
      return :anonymous if person.anonymous?
      return :invalid_email if person.email.nil? && !loadable_without_email?(person)
      return :excluded if excluded?(person)
      return :no_name unless person.named?

      :duplicate if @seen.include?(person.key)
    end

    def excluded?(person) = person.emails.any? { |email| @exclusions.include?(email) }

    # A person with no email at all is loaded when they carry a gift. One
    # whose email can't be read is not: the file can be corrected.
    def loadable_without_email?(person)
      person.raw_email.nil? && !person.gift.nil?
    end

    # The person's emails that neither Givebutter nor an earlier person in
    # this run has are the ones a contact can take without colliding with
    # another contact.
    def apply(person)
      contact, matched_on = @directory.match(person)
      fresh = person.emails.reject { |email| @seen.include?(email) || @directory.include?(email) }
      @seen.merge([*person.emails, person.key])
      outcome, changes = contact.nil? ? create(person, fresh - [person.email]) : update(person, contact, fresh)
      [outcome, changes, matched_on, contact]
    end

    def create(person, emails)
      changes = Changes.plan(person, nil, tags: tags_for(person), emails: emails)
      contact = @givebutter.create_contact(person, tags: changes.tags, emails: changes.emails) unless @dry_run
      @created[person.key] = contact
      @details[:emails_added] += changes.emails.size
      note_creation(changes, person)
      add_details(changes, person, contact, texting_off: true)
      [:created, changes]
    end

    # How the new contact reads in its note: made, subscribed (or, for a
    # person without an email, without one), tagged, and given its further
    # emails.
    def note_creation(changes, person)
      tags = changes.tags.empty? ? "" : ", with tags #{changes.tags.join(', ')}"
      how = person.email ? "subscribed to email" : "without an email address"
      @done << "created the contact, #{how}#{tags}"
      @done << "added the email #{changes.emails.join(', ')}" unless changes.emails.empty?
    end

    # An existing contact has its blanks filled; nothing about its
    # subscriptions is sent.
    def update(person, contact, emails)
      changes = Changes.plan(person, contact, tags: tags_for(person), emails: emails)
      unless changes.tags.empty?
        add_detail(:tags, person, done: "added the tags #{changes.tags.join(', ')}") do
          @givebutter.add_tags(contact, changes.tags)
        end
      end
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
      when :add then add_detail(kind, person, done: DONE_WORDS.fetch(kind), &)
      when :present, :conflict, :near, :unusable then @details[:"#{kind}_#{change}"] += 1
      end
    end

    def reject(kind, person, reason)
      @details[:"#{kind}_rejected"] += 1
      @logger.warn("#{kind} rejected: #{describe(person)}: #{reason}")
    end

    # `done` is how the change reads in the note on the contact, once made.
    def add_detail(kind, person, done:)
      yield unless @dry_run
      @details[:"#{kind}_added"] += 1
      @done << done
    rescue *FATAL_API_ERRORS
      raise
    rescue Givebutter::APIError => e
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
      @done << "recorded a gift of #{person.gift.amount_text} made #{gift_date(person.gift)}"
      gift_outcome(:recorded, person)
    rescue *FATAL_API_ERRORS
      raise
    rescue Givebutter::APIError => e
      @logger.warn("gift rejected: #{describe(person)}: #{e.message}")
      gift_outcome(:gift_rejected, person)
    end

    # Why the gift can't be recorded, or nil when it can: the contact holds
    # it already, or an earlier row of the file did.
    def gift_obstacle(person, outcome)
      return :gift_refunded if person.gift.refunded?
      return :gift_unattached unless WITH_CONTACT.include?(outcome) && contact_known?(person)

      id = person.gift.id
      :gift_present if recorded_on(contact_for(person)).include?(id) || !@recorded_now.add?(id)
    end

    def contact_for(person)
      @directory.match(person)&.first || @created[person.key]
    end

    # Whether the person has a contact, or will have once a dry run is real.
    def contact_known?(person)
      !contact_for(person).nil? || @created.key?(person.key)
    end

    # The ids of the gifts already on the contact, read from its own
    # transactions the first time one of its gifts needs recording. A
    # contact not yet made holds none.
    def recorded_on(contact)
      return Set.new if contact.nil?

      @recorded[contact.id] ||= @givebutter.transactions(contact: contact).filter_map { |t| Gifts.id_of(t) }.to_set
    end

    # -- notes -------------------------------------------------------------

    # Leaves a note in the contact's Givebutter timeline saying what this
    # run did to it, when something was done. A note Givebutter refuses is
    # a warning: the changes themselves are made.
    def note(person)
      return if @dry_run || @done.empty? || !@config.notes?

      contact = contact_for(person)
      return if contact.nil?

      @givebutter.add_note(contact, note_text(person))
      @details[:notes_added] += 1
    rescue *FATAL_API_ERRORS
      raise
    rescue Givebutter::APIError => e
      @details[:notes_rejected] += 1
      @logger.warn("note rejected: #{describe(person)}: #{e.message}")
    end

    def note_text(person)
      sentences = @done.map { |done| done.sub(/\A[a-z]/, &:upcase) }
      "giveluv, #{@origin} #{RUN_WORDS.fetch(@mode)}, #{@started_at.getutc.strftime('%Y-%m-%d')}: " \
        "#{sentences.join('. ')}. Source record: #{describe_id(person)}."
    end

    def gift_outcome(outcome, person)
      @gift_counts[outcome] += 1
      @gift_total += person.gift.amount if outcome == :recorded
      @logger.debug("#{GIFT_WORDS.fetch(outcome)}: #{describe(person)}: #{person.gift.amount_text} " \
                    "on #{gift_date(person.gift)}")
      outcome
    end

    def gift_date(gift) = gift.at.strftime("%Y-%m-%d")

    # `contact` and `matched_on` come from `apply`; a skipped person's are
    # looked up here, so the report can show the contact their email found.
    def tally(person, outcome, changes: nil, matched_on: nil, gift: nil, contact: nil)
      @counts[outcome] += 1
      if @report
        contact, matched_on = @directory.match(person) if contact.nil? && matchable?(person)
        @report << Entry.new(person: person, outcome: outcome, contact: contact, matched_on: matched_on,
                             changes: changes, gift: gift)
      end
      if outcome == :failed
        @logger.warn("failed: #{describe(person)}: #{@failures.last.error.message}")
      else
        @logger.debug("#{OUTCOME_WORDS.fetch(outcome, outcome)}: #{describe(person)}")
      end
    end

    def matchable?(person) = !person.email.nil? || loadable_without_email?(person)

    def describe(person)
      who = person.email || person.raw_email || (person.named? ? person.name : "(no email)")
      "#{who} [#{describe_id(person)}]"
    end

    def describe_id(person) = "#{ID_LABELS.fetch(@mode)} #{person.id}"

    def record_run
      @store.record_run(mode: @mode, started_at: @started_at, finished_at: @clock.now, counts: @counts)
    end

    def result
      Result.new(mode: @mode, dry_run: @dry_run, since: @since, lookup: @lookup, givebutter_contacts: @directory.size,
                 counts: @counts.dup.freeze, details: @details.dup.freeze, failures: @failures.dup.freeze,
                 conflicts: @conflicts.dup.freeze, gifts: @gift_counts.dup.freeze, gift_total: @gift_total)
    end
  end
end
