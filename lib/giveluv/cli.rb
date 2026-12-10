# frozen_string_literal: true

require "fileutils"
require "logger"
require "thor"

module Giveluv
  # The `giveluv` command.
  class CLI < Thor
    LABELS = {
      created: "Created",
      updated: "Updated",
      existing: "Already complete",
      excluded: "Excluded",
      invalid_email: "No usable email",
      anonymous: "Anonymous donor",
      duplicate: "Duplicate email",
      repeat: "Repeat donor (counted above; gift recorded)",
      no_name: "No name",
      failed: "Failed"
    }.freeze

    DETAIL_LABELS = {
      tags_added: "Contacts tagged",
      tags_rejected: "Tags rejected",
      emails_added: "Secondary emails set",
      phone_added: "Phones added",
      phone_present: "Phones already there",
      phone_conflict: "Phones differing (conflict report)",
      phone_rejected: "Phones rejected",
      phone_unusable: "Phones unusable",
      address_added: "Addresses added",
      address_present: "Addresses already there",
      address_conflict: "Addresses differing (conflict report)",
      address_near: "Addresses nearly the same (conflict report)",
      address_rejected: "Addresses rejected",
      notes_added: "Notes left on contacts",
      notes_rejected: "Notes rejected"
    }.freeze

    GIFT_LABELS = {
      recorded: "Gifts recorded",
      gift_present: "Gifts already in Givebutter",
      gift_unattached: "Gifts not recorded, no contact",
      gift_refunded: "Gifts refunded, not recorded",
      gift_reversed: "Gifts refunded after being recorded",
      gift_rejected: "Gifts rejected"
    }.freeze

    # What was left out of the gifts in a Shelterluv donations report, as
    # one of them and as several.
    LEFT_OUT_LABELS = {
      transaction: ["donation named in ignore_transactions", "donations named in ignore_transactions"],
      fund: ["donation under a fund in ignore_funds", "donations under a fund in ignore_funds"],
      donor: ["donation from a person in ignore_donors", "donations from a person in ignore_donors"],
      fee_alone: ["covered fee with no donation alongside", "covered fees with no donation alongside"],
      fee_beside: ["covered fee on top of a donation, not part of the gift",
                   "covered fees on top of a donation, not part of the gifts"]
    }.freeze

    APPLY_LABELS = {
      applied: "Applied",
      remaining: "Held back (remaining report)",
      blank: "Nothing to apply"
    }.freeze

    APPLY_DETAIL_LABELS = {
      phone_applied: "Phones added (old ones kept)",
      phone_stale: "Phones changed in Givebutter since",
      phone_unusable: "Phones unusable",
      phone_rejected: "Phones rejected",
      address_applied: "Addresses set as primary (old ones kept)",
      address_stale: "Addresses changed in Givebutter since",
      address_unusable: "Addresses unusable",
      address_rejected: "Addresses rejected",
      notes_added: "Notes left on contacts",
      notes_rejected: "Notes rejected"
    }.freeze

    # The names of the sources people are read from, for the summary and the report.
    SHELTERLUV = "Shelterluv"
    MIGHTYCAUSE = "Mightycause"

    package_name "giveluv"
    check_unknown_options!
    map %w[--version -v] => :version

    def self.exit_on_failure? = true

    def self.verbose_option
      method_option :verbose, type: :boolean, desc: "Log each person as they are processed"
    end

    def self.sync_options
      method_option :dry_run, type: :boolean, aliases: "-n",
                              desc: "Summarize what would happen without changing Givebutter or the database"
      report_options
      conflicts_option
      verbose_option
    end

    # Shelterluv's API has no donations, so a sync reads them from reports.
    def self.donations_options
      method_option :donations, type: :array, banner: "FILE...",
                                desc: "Also record the donations in these Shelterluv Donations Taken reports " \
                                      "(.xlsx or .csv) as gifts on the donors' contacts"
      campaign_option
    end

    def self.campaign_option
      method_option :campaign, type: :string, banner: "CODE",
                               desc: "The Givebutter campaign to record the gifts under; defaults to the config " \
                                     "file's `campaign`, or for Shelterluv donations its `shelterluv_campaign`"
    end

    def self.conflicts_option(desc = "Write the phone numbers and addresses that differ from the matched " \
                                     "contact's to FILE, for review and `giveluv apply`")
      method_option :conflicts, type: :string, banner: "FILE", desc: desc
    end

    def self.report_options
      method_option :report, type: :string, banner: "FILE",
                             desc: "Like --dry-run, and also write a CSV to FILE listing every person " \
                                   "and what the sync would do with them"
      method_option :import, type: :string, banner: "FILE",
                             desc: "Like --dry-run, and also write the contacts the sync would create to FILE " \
                                   "as a CSV for Givebutter's contact importer; --report then lists only " \
                                   "the people left out of it"
      emails_only_option
    end

    def self.emails_only_option
      method_option :emails_only, type: :boolean,
                                  desc: "Leave phone numbers and addresses out of the --import file, so names " \
                                        "and emails can be loaded now and the rest synced later"
    end

    desc "full", "Sync every Shelterluv person into Givebutter"
    long_desc <<~DESC
      Reads every person from Shelterluv and every contact from Givebutter, then creates a Givebutter
      contact for each person whose email address isn't there yet, matching on every email address
      each contact has.

      Each contact is created subscribed, with a name, emails and the person's Shelterluv attributes
      as tags. Its phone number and postal address are then added one at a time, so a value
      Givebutter rejects costs only that detail.

      A person whose email matches an existing contact has that contact's blanks filled: the tags it
      lacks, a phone number if it has none, an address if it has none. Whatever the contact already
      holds is taken as correct and left alone, and its subscriptions are never touched.

      With --report FILE, nothing is changed. Instead a CSV is written listing every person and what
      the sync would do with them, for review before a real run.

      With --shelterluv FILE..., the people are read from Shelterluv custom reports instead of its
      API, for when the API isn't available; Givebutter is still read and written through its API.

      With --donations FILE..., the donations in Shelterluv's Donations Taken reports are recorded as
      well, each as a gift on the donor's contact, once: see `giveluv help donations`. Shelterluv's
      API has no donations, so a report is the only way to read them.
    DESC
    sync_options
    donations_options
    method_option :shelterluv, type: :array, banner: "FILE...",
                               desc: "Read people from these Shelterluv custom reports (.xlsx or .csv) " \
                                     "instead of the Shelterluv API"
    def full
      sync(:full) do |config|
        shelterluv = options[:shelterluv] ? ShelterluvExport.load(*options[:shelterluv]) : shelterluv_api(config)
        [shelterluv, givebutter_api(config)]
      end
    end

    desc "incremental", "Sync Shelterluv people added or adopting since the previous sync"
    long_desc <<~DESC
      Reads only the people added to Shelterluv, or who adopted, since the previous sync began, and
      syncs them as `giveluv full` would. Run `giveluv full` once first. The few people are looked
      up in Givebutter by email rather than every contact being listed.

      This doesn't notice a record corrected in Shelterluv after it was added; an occasional
      `giveluv full` picks those up.

      With --donations FILE..., the donations in Shelterluv's Donations Taken reports are recorded as
      well: see `giveluv help donations`. Every contact is then listed after all, since a donor
      without an email can only be matched by name.
    DESC
    sync_options
    donations_options
    def incremental
      sync(:incremental, lookup: true) { |config| api_clients(config) }
    end

    desc "review [REPORT.csv]", "Preview a full sync from exported files instead of the APIs"
    long_desc <<~DESC
      Works like `giveluv full --report`, but reads the people from a Shelterluv custom report and
      the contacts from Givebutter's exports, so no API keys are needed. Nothing is changed.

      Each Shelterluv report (.xlsx or .csv) must have Person ID, Name and Primary Email columns;
      Street Address 1, Street Address 2, City, State, Zip, Primary Phone, Secondary Email, Attributes
      and Dangerous Flag are used when present. Several reports are read in turn.

      Givebutter exports people and companies separately; pass both files to --givebutter.

      With REPORT.csv, a CSV listing every person and what the sync would do is written there.
      Without it, only the summary is printed.

      With --import FILE, the contacts the sync would create are written to FILE in the format of
      Givebutter's contact importer, ready to upload, and REPORT.csv lists only the people left
      out of it and why.
    DESC
    method_option :shelterluv, type: :array, required: true, banner: "FILE...",
                               desc: "Shelterluv custom reports of people (.xlsx or .csv)"
    method_option :givebutter, type: :array, required: true, banner: "FILE...",
                               desc: "Givebutter contact exports (.csv): the contacts file and the companies file"
    method_option :import, type: :string, banner: "FILE",
                           desc: "Write the contacts the sync would create to FILE as a CSV for Givebutter's " \
                                 "contact importer; REPORT.csv then lists only the people left out of it"
    emails_only_option
    verbose_option
    def review(report_file = nil)
      sync(:full, title: "Review from exported files", report_path: report_file, dry_run: true) do
        [ShelterluvExport.load(*options[:shelterluv]), GivebutterExport.load(*options[:givebutter])]
      end
    end

    desc "mightycause FILE...", "Import the donors in Mightycause donation exports into Givebutter"
    long_desc <<~DESC
      Reads every donation in the Mightycause exports (.csv) and loads the donors into Givebutter,
      deduped by email against every contact already there. Each export needs Tracking #, Donor First
      Name, Donor Last Name and Email columns; Address, City, State, Zip and the Primary Phone Number
      column are used when present.

      A donor whose email isn't in Givebutter is created, subscribed, with their phone number and
      address. A donor whose email matches a contact has that contact's blanks filled, as a sync
      does: the tags given with --tag, a phone number if it has none, an address if it has none.
      Whatever the contact already holds is kept. Where the file's phone number or address differs
      from the contact's, the row goes into the conflict report, written next to the first export
      as NAME-conflicts.csv unless --conflicts says otherwise, for a person to go through and hand
      to `giveluv apply`.

      Each gift is then recorded as a transaction on the donor's contact, under the Givebutter campaign
      named by --campaign or the config file, with its amount, date, payment method, and a note
      carrying the Mightycause tracking number, the event, the designation and any dedication. A gift whose tracking number Givebutter already holds is left alone, so the
      same export can be run again. Anonymous gifts have no donor to go on and are listed in the
      report instead; refunded gifts are not recorded. --no-contributions loads the donors only.

      A donor with a name but no email, as a check brings, is loaded all the same so the gift has
      a contact: matched by name to a contact that shares their phone number or address, or that
      has no email either, and otherwise created without one. The report's Matched on column says
      which.

      A donor who gave more than once is loaded once, from their first row, and every gift is
      recorded.

      Run it with --dry-run or --report FILE first: the report lists every row and what would
      happen to it. The conflict report is written either way.
    DESC
    sync_options
    method_option :tag, type: :string, repeatable: true, banner: "TAG",
                        desc: "Tag every donor in the file with this Givebutter tag; repeat for more than one"
    method_option :contributions, type: :boolean, default: true,
                                  desc: "Record each gift as a transaction on the donor's contact"
    campaign_option
    def mightycause(*files)
      raise Thor::Error, "Give at least one Mightycause export to read" if files.empty?

      conflicts = options[:conflicts] || sibling(files.first, "-conflicts.csv")
      sync(:import, title: "Mightycause import", source: MIGHTYCAUSE, conflicts_path: conflicts,
                    gifts: options[:contributions] != false, campaign: options[:campaign]) do |config|
        [MightycauseExport.load(*files, tags: options[:tag] || []), givebutter_api(config)]
      end
    end

    desc "donations FILE...", "Record the donations in Shelterluv donation reports as gifts in Givebutter"
    long_desc <<~DESC
      Reads Shelterluv's Donations Taken report (exported as .xlsx or .csv) and records each
      transaction as a gift on the donor's Givebutter contact, under the campaign
      named by --campaign or the config file. Shelterluv's API has no donations, so a report is
      the only way to read them. `giveluv full --donations FILE...` does the same after syncing
      the people.

      The rows sharing a Transaction ID are one gift, of the donation. A card fee the donor
      covered on top is not part of the gift, as it isn't of Givebutter's own gifts; the note
      names it and the summary counts it. The gift carries the transaction's date, its payment
      type as one of Givebutter's methods, and a note with the Shelterluv transaction ID, the
      fund, the memo and a check's number. A transaction Givebutter already holds, by that ID, is left
      alone, so a report covering every year can be run again and again as donations come in.

      A donation refunded or voided in the report is not recorded. One refunded after an earlier
      run recorded it can't be taken back through Givebutter's API: it is counted and named in a
      warning, to be removed in the dashboard. A refund of a donation the report doesn't include
      is named in a warning too.

      The donor is matched as a sync matches a person: by email against every contact, or, for a
      donor without an email, by name to a contact that shares their phone number or address or
      has no email either. A donor Givebutter doesn't know is created, with their phone number
      and address.

      A covered fee with no donation alongside, as when a customer covers the card fee on an
      adoption, is left out unless the config file says `covered_fees_alone: true`. The config
      file can leave donations out as well: `ignore_funds` by the report's Fund / GL Code,
      `ignore_donors` by Person ID and `ignore_transactions` by Transaction ID. What is left out
      is counted in the summary.

      Run it with --dry-run or --report FILE first: the report lists every transaction and what
      would happen to it.
    DESC
    sync_options
    campaign_option
    def donations(*files)
      raise Thor::Error, "Give at least one Shelterluv donations report to read" if files.empty?

      sync(:import, title: "Shelterluv donations", donations: files) { |config| [nil, givebutter_api(config)] }
    end

    desc "apply CONFLICTS.csv", "Apply the phone numbers and addresses in a reviewed conflict report"
    long_desc <<~DESC
      Reads a conflict report, as `giveluv mightycause` or a sync with --conflicts writes it, after
      someone has gone through it, and puts the New phone and New address of each row on the
      Givebutter contact, each as the contact's new primary. The old numbers and addresses stay
      on the contact: nothing is removed. Delete the rows that shouldn't change, blank the New
      phone or New street of a detail that shouldn't, and correct any value before running this.

      Each contact is read from Givebutter first, and a detail is changed only if the contact's
      phone numbers or addresses still read as the report's Givebutter columns say. A contact that
      changed since, a value that can't be used, and a change Givebutter rejects are left alone
      and written, with a note and the contact's current details, to a remaining report, named
      NAME-remaining.csv next to the input unless --conflicts says otherwise. Look through that
      file and run `giveluv apply` on it.

      With --dry-run, every check is made and nothing is changed or written.
    DESC
    method_option :dry_run, type: :boolean, aliases: "-n",
                            desc: "Check every row and say what would be applied without changing Givebutter"
    conflicts_option("Write the rows not applied to FILE instead of NAME-remaining.csv next to the input")
    verbose_option
    def apply(file)
      config = load_config
      remaining_path = expand(options[:conflicts] || sibling(file, "-remaining.csv"))
      conflicts = Conflicts.read(File.expand_path(file))
      result = Resolve.new(conflicts: conflicts, givebutter: givebutter_api(config), config: config,
                           dry_run: options[:dry_run] == true, logger: logger).call
      summarize_apply(result, conflicts.size)
      write_remaining(result, remaining_path)
      return if result.success?

      raise Thor::Error, "#{count(result.failures.size, 'row was', 'rows were')} rejected; see the warnings above."
    rescue Giveluv::Error, *API_ERRORS => e
      raise Thor::Error, e.message
    end

    desc "init", "Create the config file and the exclusion list"
    def init
      FileUtils.mkdir_p(paths.config_dir)
      create_file(paths.config_file, Config::TEMPLATE, mode: 0o600)
      create_file(paths.exclusions_file, Exclusions::TEMPLATE, mode: 0o644)
    end

    desc "status", "Show the last sync and where giveluv keeps its files"
    def status
      Store.open(paths.database_file) { |store| say "Last sync    #{describe_run(store.last_run)}" }
      say "Config       #{paths.config_file}#{' (missing)' unless File.exist?(paths.config_file)}"
      excluded = Exclusions.load(paths.exclusions_file).size
      say "Exclusions   #{paths.exclusions_file} (#{count(excluded, 'address', 'addresses')})"
      say "Database     #{paths.database_file}"
    end

    desc "version", "Print the giveluv version"
    def version
      say "giveluv #{VERSION}"
    end

    private

    # Runs one sync. The block is given the config and returns the Shelterluv
    # and Givebutter sources to read from, so the API connections are only
    # made, and their keys only required, when they are going to be used.
    # `donations` are the paths of Shelterluv donations reports to read
    # after the people, if any.
    def sync(mode, title: "#{mode.to_s.capitalize} sync", source: SHELTERLUV, report_path: options[:report],
             conflicts_path: options[:conflicts], donations: options[:donations], gifts: true,
             campaign: options[:campaign], lookup: false, dry_run: options[:dry_run] == true)
      config = load_config
      outputs = output_paths(report: report_path, import: options[:import], conflicts: conflicts_path)
      report = outputs.except(:conflicts).empty? ? nil : Report.new(source: source)
      people, givebutter = yield config
      settings = { gifts: gifts, campaign: campaign || config.campaign_for(source), origin: source, lookup: lookup,
                   report: report, donations: donations_export(donations, config), dry_run: dry_run || !report.nil? }
      result = Store.open(paths.database_file) do |store|
        build_sync(mode, config, store, source: people, givebutter: givebutter, **settings).call
      end
      summarize(result, title, source, **settings.slice(:donations, :campaign))
      write_outputs(report, outputs, config)
      write_conflicts(result, outputs[:conflicts])
      finish(result)
    rescue Giveluv::Error, *API_ERRORS => e
      raise Thor::Error, e.message
    end

    def finish(result)
      return if result.success?

      raise Thor::Error, "#{count(result.failures.size, 'person', 'people')} failed; see the warnings above."
    end

    def api_clients(config)
      [shelterluv_api(config), givebutter_api(config)]
    end

    # The API gems log each request with --verbose, and each retry always.
    def shelterluv_api(config) = ShelterluvAPI.connect(config, logger: logger)
    def givebutter_api(config) = GivebutterAPI.connect(config, logger: logger)

    def build_sync(mode, config, store, source:, givebutter:, donations:, gifts:, campaign:, origin:, lookup:,
                   report:, dry_run:)
      Sync.new(
        source: source, donations: donations, givebutter: givebutter, store: store, config: config, mode: mode,
        gifts: gifts, campaign: campaign, origin: origin, lookup: lookup,
        exclusions: Exclusions.load(paths.exclusions_file), dry_run: dry_run, report: report, logger: logger
      )
    end

    # The Shelterluv donations reports at `files`, read as the config says
    # to; nil when none were asked for.
    def donations_export(files, config)
      return nil if files.nil?
      raise Thor::Error, "Give at least one Shelterluv donations report to read" if files.empty?

      ShelterluvDonationsExport.load(*files, ignore_funds: config.ignored_funds,
                                             ignore_donors: config.ignored_donors,
                                             ignore_transactions: config.ignored_transactions,
                                             fees_alone: config.covered_fees_alone?)
    end

    # What was left out of the gifts in the donations reports, so the run
    # can be squared with the report's total, and the refunds in them that
    # cancel no donation there, which a person must look into.
    def summarize_donations(donations)
      say "" unless donations.left_out.empty?
      donations.left_out.each do |left|
        say "Left out: #{count(left.count, *LEFT_OUT_LABELS.fetch(left.reason))} (#{money(left.total)})"
      end
      donations.unmatched_refunds.each do |refund|
        warn "Warning: #{refund.id}, a refund of #{money(refund.amount)} to #{refund.name} on " \
             "#{refund.at.strftime('%Y-%m-%d')}, matches no donation in the report. If that donation is in " \
             "Givebutter, remove it there."
      end
    end

    # Output files are checked for a folder up front rather than after the
    # whole sync has run.
    def output_paths(**paths)
      paths.compact.transform_values { |path| expand(path) }
    end

    # A file next to `path`, named after it: "a/Donations.csv" and
    # "-conflicts.csv" give "a/Donations-conflicts.csv".
    def sibling(path, suffix)
      path.sub(%r{(\.[^./]+)?\z}, suffix)
    end

    def expand(path)
      path = File.expand_path(path)
      folder = File.dirname(path)
      raise Thor::Error, "Can't write to #{folder}: no such folder" unless File.directory?(folder)

      path
    end

    # Writes the import file, if asked for, and the report, if asked for. When
    # both are written, the report leaves out the people in the import file.
    def write_outputs(report, outputs, config)
      return if report.nil?

      say ""
      if outputs[:import]
        import = ImportFile.new(report.entries, config: config, details: options[:emails_only] != true)
        import.write(outputs[:import])
        say "Import file written to #{outputs[:import]} (#{count(import.size, 'contact', 'contacts')})"
        report = report.except(*ImportFile::OUTCOMES)
      end
      return unless outputs[:report]

      report.write(outputs[:report])
      say "Report written to #{outputs[:report]} (#{count(report.size, 'person', 'people')})"
    end

    # The conflict report is written whenever asked for, dry run or not: it
    # is the next thing to work on either way. Nothing is written when there
    # are no conflicts.
    def write_conflicts(result, path)
      return if path.nil?

      conflicts = Conflicts.from_entries(result.conflicts)
      say "" if options[:report].nil? && options[:import].nil?
      if conflicts.empty?
        say "No phone numbers or addresses differ from Givebutter's; no conflict report written"
      else
        conflicts.write(path)
        say "Conflict report written to #{path} (#{count(conflicts.size, 'contact', 'contacts')}); " \
            "review it, then run: giveluv apply #{path}"
      end
    end

    def write_remaining(result, path)
      return if result.dry_run || result.remaining.empty?

      result.remaining.write(path)
      say ""
      say "Remaining report written to #{path} (#{count(result.remaining.size, 'contact', 'contacts')}); " \
          "review it, then run: giveluv apply #{path}"
    end

    def summarize_apply(result, rows)
      say headline(result, "Apply conflict report")
      say "  Rows             #{number(rows)}"
      say ""
      tabulate(result.counts, APPLY_LABELS)
      say ""
      tabulate(result.details, APPLY_DETAIL_LABELS)
    end

    def load_config
      config = Config.load(paths.config_file)
      warn "Warning: #{config.path} is readable by other users. Run: chmod 600 #{config.path}" if config.world_readable?
      config
    end

    def paths
      @paths ||= Paths.new
    end

    def logger
      Logger.new($stderr, level: options[:verbose] ? Logger::DEBUG : Logger::WARN,
                          formatter: ->(_severity, _time, _program, message) { "#{message}\n" })
    end

    def create_file(path, content, mode:)
      if File.exist?(path)
        say "Kept     #{path}"
      else
        File.write(path, content, perm: mode)
        say "Created  #{path}"
      end
    end

    # `donations` is the Shelterluv donations export the run read, if any,
    # and `campaign` the code of the campaign its gifts went under.
    def summarize(result, title, source, donations: nil, campaign: nil)
      summarize_people(result, title, source)
      summarize_gifts(result, campaign) if result.gifts?
      summarize_donations(donations) unless donations.nil?
    end

    def summarize_people(result, title, source)
      say headline(result, title)
      say "  Givebutter       #{number(result.givebutter_contacts)} contacts#{' found by email' if result.lookup}"
      say format("  %-16<source>s %<read>s", source: source, read: read(result))
      say ""
      tabulate(result.counts, LABELS)
      say ""
      tabulate(result.details, DETAIL_LABELS)
    end

    def summarize_gifts(result, campaign)
      say ""
      say format("  %-44<label>s %8<code>s", label: "Campaign the gifts go under", code: campaign)
      tabulate(result.gifts, GIFT_LABELS)
      say format("  %-44<label>s %8<total>s", label: "Gifts recorded, total", total: money(result.gift_total))
    end

    def tabulate(totals, labels)
      totals.each do |key, total|
        say format("  %-44<label>s %8<total>s", label: labels.fetch(key), total: number(total))
      end
    end

    # What was read from the source: the people, and the donations handed
    # to the sync alongside them, or the donations alone.
    def read(result)
      people = "#{number(result.people)} people#{since(result)}"
      return people if result.donations.zero?

      donations = count(result.donations, "donation", "donations")
      result.people.zero? && result.mode == :import ? donations : "#{people}, #{donations}"
    end

    def headline(result, title)
      result.dry_run ? "#{title} (dry run, nothing was changed)" : title
    end

    def since(result)
      result.since ? " since #{result.since.getutc.strftime('%Y-%m-%d %H:%M UTC')}" : ""
    end

    def describe_run(run)
      return "never" if run.nil?

      "#{run.mode}, #{run.started_at.getutc.strftime('%Y-%m-%d %H:%M UTC')}"
    end

    def count(value, singular, plural)
      "#{number(value)} #{value == 1 ? singular : plural}"
    end

    def money(value)
      whole, cents = format("%.2f", value).split(".")
      "$#{number(whole)}.#{cents}"
    end

    def number(value)
      value.to_s.gsub(/(\d)(?=(\d{3})+\z)/, '\1,')
    end
  end
end
