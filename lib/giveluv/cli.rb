# frozen_string_literal: true

require "fileutils"
require "logger"
require "thor"

module Giveluv
  # The `giveluv` command.
  class CLI < Thor
    LABELS = {
      created_active: "Created subscribed",
      created_inactive: "Created unsubscribed",
      updated: "Updated (tagged)",
      existing: "Left alone (untagged)",
      excluded: "Excluded",
      invalid_email: "No usable email",
      duplicate: "Duplicate email",
      failed: "Failed"
    }.freeze

    DETAIL_LABELS = {
      phone_added: "Phones set",
      phone_rejected: "Phones rejected",
      phone_unusable: "Phones unusable",
      address_added: "Addresses set",
      address_rejected: "Addresses rejected"
    }.freeze

    package_name "giveluv"
    check_unknown_options!
    map %w[--version -v] => :version

    def self.exit_on_failure? = true

    def self.months_option
      method_option :months, type: :numeric, banner: "N",
                             desc: "Adopters who last adopted more than N months ago are created inactive " \
                                   "(default: active_months in the config file, or 24)"
    end

    def self.verbose_option
      method_option :verbose, type: :boolean, desc: "Log each adopter as it is processed"
    end

    def self.sync_options
      months_option
      method_option :dry_run, type: :boolean, aliases: "-n",
                              desc: "Summarize what would happen without changing Givebutter or the database"
      report_options
      verbose_option
    end

    def self.report_options
      method_option :report, type: :string, banner: "FILE",
                             desc: "Like --dry-run, and also write a CSV to FILE listing every adopter " \
                                   "and what the sync would do with them"
      method_option :import, type: :string, banner: "FILE",
                             desc: "Like --dry-run, and also write the contacts the sync would create to FILE " \
                                   "as a CSV for Givebutter's contact importer; --report then lists only " \
                                   "the adopters left out of it"
      emails_only_option
    end

    def self.emails_only_option
      method_option :emails_only, type: :boolean,
                                  desc: "Leave phone numbers and addresses out of the --import file, so names " \
                                        "and emails can be loaded now and the rest synced later"
    end

    desc "full", "Sync every Shelterluv adopter into Givebutter"
    long_desc <<~DESC
      Reads every adopter from Shelterluv and every contact from Givebutter, then creates a tagged
      Givebutter contact for each adopter whose email address isn't there yet.

      Adopters who adopted within the last --months months are created subscribed. Older adopters are
      created unsubscribed, so they exist in Givebutter but stay out of appeals.

      Each contact is created with a name and email. Its phone number and postal address are then
      set one at a time, so a value Givebutter rejects costs only that detail.

      An adopter whose email matches a contact already carrying the tag has that contact's phone and
      address refreshed from Shelterluv; its subscriptions are never touched. A contact without the
      tag is left alone entirely.

      With --report FILE, nothing is changed. Instead a CSV is written listing every adopter and what
      the sync would do with them, for review before a real run.
    DESC
    sync_options
    def full
      sync(:full) { |config| api_clients(config) }
    end

    desc "incremental", "Sync Shelterluv adopters since the previous sync"
    long_desc <<~DESC
      Reads only the adopters who adopted since the previous sync began, and creates a Givebutter
      contact for each one whose email address isn't there yet. Run `giveluv full` once first.

      This doesn't notice an email address corrected in Shelterluv after the adoption; an occasional
      `giveluv full` picks those up.
    DESC
    sync_options
    def incremental
      sync(:incremental) { |config| api_clients(config) }
    end

    desc "review [REPORT.csv]", "Preview a full sync from exported files instead of the APIs"
    long_desc <<~DESC
      Works like `giveluv full --report`, but reads the adopters from a Shelterluv custom report and
      the contacts from Givebutter's exports, so no API keys are needed. Nothing is changed.

      The Shelterluv report (.xlsx or .csv) must have Person ID, Name, Primary Email and Date Created
      columns; Street Address 1, Street Address 2, City, State, Zip and Primary Phone are used when
      present. Shelterluv doesn't export an adoption date, so the date the person was added decides
      which adopters fall inside the --months window.

      Givebutter exports people and companies separately; pass both files to --givebutter.

      With REPORT.csv, a CSV listing every adopter and what the sync would do is written there.
      Without it, only the summary is printed.

      With --import FILE, the contacts the sync would create are written to FILE in the format of
      Givebutter's contact importer, ready to upload, and REPORT.csv lists only the adopters left
      out of it and why.
    DESC
    method_option :shelterluv, type: :string, required: true, banner: "FILE",
                               desc: "Shelterluv custom report of adopters (.xlsx or .csv)"
    method_option :givebutter, type: :array, required: true, banner: "FILE...",
                               desc: "Givebutter contact exports (.csv): the contacts file and the companies file"
    method_option :import, type: :string, banner: "FILE",
                           desc: "Write the contacts the sync would create to FILE as a CSV for Givebutter's " \
                                 "contact importer; REPORT.csv then lists only the adopters left out of it"
    emails_only_option
    months_option
    verbose_option
    def review(report_file = nil)
      sync(:full, title: "Review from exported files", report_path: report_file, dry_run: true) do
        [Shelterluv::Export.load(options[:shelterluv]), Givebutter::Export.load(*options[:givebutter])]
      end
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
    # and Givebutter sources to read from, so the API clients are only built,
    # and their keys only required, when they are going to be used.
    def sync(mode, title: "#{mode.to_s.capitalize} sync", report_path: options[:report],
             dry_run: options[:dry_run] == true)
      config = load_config
      outputs = { report: report_path, import: options[:import] }.compact.transform_values { |path| expand(path) }
      report = outputs.empty? ? nil : Report.new(months: months(config))
      shelterluv, givebutter = yield config
      result = Store.open(paths.database_file) do |store|
        build_sync(mode, config, store, shelterluv: shelterluv, givebutter: givebutter,
                                        report: report, dry_run: dry_run || !report.nil?).call
      end
      summarize(result, title)
      write_outputs(report, outputs, config)
      return if result.success?

      raise Thor::Error, "#{count(result.failures.size, 'adopter', 'adopters')} failed; see the warnings above."
    rescue Giveluv::Error => e
      raise Thor::Error, e.message
    end

    def api_clients(config)
      [
        Shelterluv::Client.new(api_key: config.shelterluv_api_key, base_url: config.shelterluv_url),
        Givebutter::Client.new(api_key: config.givebutter_api_key, base_url: config.givebutter_url)
      ]
    end

    def build_sync(mode, config, store, shelterluv:, givebutter:, report:, dry_run:)
      Sync.new(
        shelterluv: shelterluv, givebutter: givebutter, store: store, config: config, mode: mode,
        exclusions: Exclusions.load(paths.exclusions_file),
        months: months(config), dry_run: dry_run, report: report, logger: logger
      )
    end

    # Output files are checked for a folder up front rather than after the
    # whole sync has run.
    def expand(path)
      path = File.expand_path(path)
      folder = File.dirname(path)
      raise Thor::Error, "Can't write to #{folder}: no such folder" unless File.directory?(folder)

      path
    end

    # Writes the import file, if asked for, and the report, if asked for. When
    # both are written, the report leaves out the adopters in the import file.
    def write_outputs(report, outputs, config)
      return if report.nil?

      say ""
      if outputs[:import]
        import = Givebutter::ImportFile.new(report.entries, config: config, details: options[:emails_only] != true)
        import.write(outputs[:import])
        say "Import file written to #{outputs[:import]} (#{count(import.size, 'contact', 'contacts')})"
        report = report.except(*Givebutter::ImportFile::OUTCOMES)
      end
      return unless outputs[:report]

      report.write(outputs[:report])
      say "Report written to #{outputs[:report]} (#{count(report.size, 'adopter', 'adopters')})"
    end

    def load_config
      config = Config.load(paths.config_file)
      warn "Warning: #{config.path} is readable by other users. Run: chmod 600 #{config.path}" if config.world_readable?
      config
    end

    def months(config)
      value = options[:months]
      return config.active_months if value.nil?
      return value.to_i if value.positive? && value == value.to_i

      raise Thor::Error, "--months must be a positive whole number"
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

    def summarize(result, title)
      say headline(result, title)
      say "  Active window    #{result.months} months (adopted since #{result.cutoff.strftime('%Y-%m-%d')})"
      say "  Givebutter       #{number(result.givebutter_contacts)} contacts"
      say "  Shelterluv       #{number(result.adopters)} adopters#{since(result)}"
      say ""
      tabulate(result.counts, LABELS)
      say ""
      tabulate(result.details, DETAIL_LABELS)
    end

    def tabulate(totals, labels)
      totals.each do |key, total|
        say format("  %-22<label>s %8<total>s", label: labels.fetch(key), total: number(total))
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

      "#{run.mode}, #{run.started_at.getutc.strftime('%Y-%m-%d %H:%M UTC')}, #{run.months}-month window"
    end

    def count(value, singular, plural)
      "#{number(value)} #{value == 1 ? singular : plural}"
    end

    def number(value)
      value.to_s.gsub(/(\d)(?=(\d{3})+\z)/, '\1,')
    end
  end
end
