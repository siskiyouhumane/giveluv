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
      no_name: "No name",
      failed: "Failed"
    }.freeze

    # On an import, a repeat row is a person already counted; their gift is
    # still recorded, which the plain label hides.
    IMPORT_LABELS = LABELS.merge(duplicate: "Repeat donor (counted above; gift recorded)").freeze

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
      gift_rejected: "Gifts rejected"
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
    DESC
    sync_options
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
    DESC
    sync_options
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
    method_option :campaign, type: :string, banner: "CODE",
                             desc: "The Givebutter campaign to record the gifts under; defaults to `campaign` " \
                                   "in the config file"
    def mightycause(*files)
      raise Thor::Error, "Give at least one Mightycause export to read" if files.empty?

      conflicts = options[:conflicts] || sibling(files.first, "-conflicts.csv")
      sync(:import, title: "Mightycause import", source: MIGHTYCAUSE, conflicts_path: conflicts,
                    gifts: options[:contributions] != false, campaign: options[:campaign]) do |config|
        [MightycauseExport.load(*files, tags: options[:tag] || []), givebutter_api(config)]
      end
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
    def sync(mode, title: "#{mode.to_s.capitalize} sync", source: SHELTERLUV, report_path: options[:report],
             conflicts_path: options[:conflicts], gifts: true, campaign: nil, lookup: false,
             dry_run: options[:dry_run] == true)
      config = load_config
      outputs = output_paths(report: report_path, import: options[:import], conflicts: conflicts_path)
      report = outputs.except(:conflicts).empty? ? nil : Report.new(source: source)
      people, givebutter = yield config
      settings = { gifts: gifts, campaign: campaign, origin: source, lookup: lookup, report: report,
                   dry_run: dry_run || !report.nil? }
      result = Store.open(paths.database_file) do |store|
        build_sync(mode, config, store, source: people, givebutter: givebutter, **settings).call
      end
      summarize(result, title, source)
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

    def build_sync(mode, config, store, source:, givebutter:, gifts:, campaign:, origin:, lookup:, report:, dry_run:)
      Sync.new(
        source: source, givebutter: givebutter, store: store, config: config, mode: mode, gifts: gifts,
        campaign: campaign || config.campaign, origin: origin, lookup: lookup,
        exclusions: Exclusions.load(paths.exclusions_file), dry_run: dry_run, report: report, logger: logger
      )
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

    def summarize(result, title, source)
      say headline(result, title)
      say "  Givebutter       #{number(result.givebutter_contacts)} contacts#{' found by email' if result.lookup}"
      say format("  %-16<source>s %<people>s people%<since>s", source: source, people: number(result.people),
                                                               since: since(result))
      say ""
      tabulate(result.counts, result.mode == :import ? IMPORT_LABELS : LABELS)
      say ""
      tabulate(result.details, DETAIL_LABELS)
      return unless result.gifts?

      say ""
      tabulate(result.gifts, GIFT_LABELS)
      say format("  %-44<label>s %8<total>s", label: "Gifts recorded, total", total: money(result.gift_total))
    end

    def tabulate(totals, labels)
      totals.each do |key, total|
        say format("  %-44<label>s %8<total>s", label: labels.fetch(key), total: number(total))
      end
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
