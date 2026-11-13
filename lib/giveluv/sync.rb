# frozen_string_literal: true

require "date"
require "logger"

module Giveluv
  # One sync run: read adopters from Shelterluv, decide what each one needs,
  # and apply it to Givebutter.
  #
  # A `:full` sync reads every adopter. An `:incremental` sync reads those who
  # adopted since the previous sync began (minus a day of overlap). Either
  # way, each adopter lands in exactly one of OUTCOMES.
  #
  # An adopter whose email is new to Givebutter is created, tagged, and
  # subscribed or not according to the active window. One whose email matches
  # a contact carrying the tag is giveluv's to keep current: its phone and
  # address are refreshed from Shelterluv, but its subscriptions are never
  # touched again, so someone who unsubscribes stays unsubscribed. A contact
  # without the tag is left alone entirely.
  class Sync
    MODES = %i[full incremental].freeze

    OUTCOMES = %i[created_active created_inactive updated existing excluded invalid_email duplicate failed].freeze

    # Incremental syncs reach back this far past the last run, so an adoption
    # recorded while that run was in flight isn't missed.
    OVERLAP = 24 * 60 * 60

    # What happened to the phone numbers and addresses of created and updated
    # contacts. These are tallied apart from OUTCOMES: a rejected phone number
    # doesn't change the fact that the contact was created.
    DETAILS = %i[phone_added phone_rejected phone_unusable address_added address_rejected].freeze

    Failure = Data.define(:person, :error)

    # One adopter and what the sync decided: handed to the report, if any.
    # `contact` is the Givebutter contact the adopter's email matched.
    Entry = Data.define(:person, :outcome, :contact)

    Result = Data.define(:mode, :dry_run, :months, :cutoff, :since, :givebutter_contacts, :counts, :details,
                         :failures) do
      def success? = failures.empty?
      def adopters = counts.values.sum
    end

    def initialize(shelterluv:, givebutter:, store:, config:, mode:, exclusions: Exclusions.new,
                   months: config.active_months, dry_run: false, report: nil, logger: Logger.new(nil), clock: Time)
      raise ArgumentError, "mode must be one of #{MODES.join(', ')}" unless MODES.include?(mode)

      @shelterluv = shelterluv
      @givebutter = givebutter
      @store = store
      @config = config
      @exclusions = exclusions
      @mode = mode
      @months = months
      @dry_run = dry_run
      @report = report
      @logger = logger
      @clock = clock
    end

    def call
      prepare
      @shelterluv.adopters(since: @since).each { |person| tally(person, outcome_for(person)) }
      record_run unless @dry_run
      result
    end

    private

    def prepare
      @started_at = @clock.now
      @since = watermark
      @cutoff = months_before(@started_at, @months)
      @directory = Givebutter::Directory.new(@givebutter.contacts)
      @recent_ids = recent_adopter_ids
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

    def months_before(time, months)
      (time.getutc.to_datetime << months).to_time.getutc
    end

    # The IDs of everyone who adopted inside the active window, or nil when
    # the adopters being synced are all inside it by construction.
    #
    # Shelterluv person records carry no adoption date, so recency comes from
    # asking the API a second time for adopters since the cutoff.
    def recent_adopter_ids
      return nil if @since && @since >= @cutoff

      @shelterluv.adopters(since: @cutoff).to_set(&:id)
    end

    def outcome_for(person)
      email = person.email
      return :invalid_email if email.nil?
      return :excluded if @exclusions.include?(email)
      return :duplicate unless @seen.add?(email)

      apply(person, @directory[email])
    rescue AuthenticationError, RetriesExhaustedError
      raise # nothing after this would succeed either
    rescue APIError => e
      @failures << Failure.new(person: person, error: e)
      :failed
    end

    def apply(person, contact)
      if contact.nil?
        create(person)
      elsif contact.tagged?(@config.tag)
        update(person, contact)
      else
        :existing
      end
    end

    def active?(person)
      @recent_ids.nil? || @recent_ids.include?(person.id)
    end

    def create(person)
      active = active?(person)
      contact = @givebutter.create_contact(person, tags: [@config.tag], subscribed: active) unless @dry_run
      add_details(person, contact, unsubscribe_mail: !active)
      active ? :created_active : :created_inactive
    end

    # A contact giveluv manages gets Shelterluv's current phone number and
    # address. Nothing about its subscriptions is sent.
    def update(person, contact)
      add_details(person, contact, unsubscribe_mail: false)
      :updated
    end

    # The phone number and the address each go in their own request, so
    # Givebutter rejecting one costs only that detail.
    def add_details(person, contact, unsubscribe_mail:)
      add_detail(:phone, person) { @givebutter.add_phone(contact, person) } if person.phone
      @details[:phone_unusable] += 1 if person.phone.nil? && person.raw_phone
      return unless person.address

      add_detail(:address, person) do
        @givebutter.add_address(contact, person, country: @config.country, unsubscribe_mail: unsubscribe_mail)
      end
    end

    def add_detail(kind, person)
      yield unless @dry_run
      @details[:"#{kind}_added"] += 1
    rescue AuthenticationError, RetriesExhaustedError
      raise
    rescue APIError => e
      @details[:"#{kind}_rejected"] += 1
      @logger.warn("#{kind} rejected: #{describe(person)}: #{e.message}")
    end

    def tally(person, outcome)
      @counts[outcome] += 1
      @report << Entry.new(person: person, outcome: outcome, contact: @directory[person.email]) if @report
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
      @store.record_run(mode: @mode, started_at: @started_at, finished_at: @clock.now, months: @months, counts: @counts)
    end

    def result
      Result.new(mode: @mode, dry_run: @dry_run, months: @months, cutoff: @cutoff, since: @since,
                 givebutter_contacts: @directory.size, counts: @counts.dup.freeze,
                 details: @details.dup.freeze, failures: @failures.dup.freeze)
    end
  end
end
