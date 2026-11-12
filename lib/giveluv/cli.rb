# frozen_string_literal: true

require "fileutils"
require "logger"
require "thor"

module Giveluv
  # The `giveluv` command.
  class CLI < Thor
    LABELS = {
      created_active: "Created active",
      created_inactive: "Created inactive",
      activated: "Activated",
      existing: "Already in Givebutter",
      excluded: "Excluded",
      invalid_email: "No usable email",
      duplicate: "Duplicate email",
      failed: "Failed"
    }.freeze

    DETAIL_LABELS = {
      phone_added: "Phones added",
      phone_rejected: "Phones rejected",
      phone_unusable: "Phones unusable",
      address_added: "Addresses added",
      address_rejected: "Addresses rejected"
    }.freeze

    package_name "giveluv"
    check_unknown_options!
    map %w[--version -v] => :version

    def self.exit_on_failure? = true

    def self.sync_options
      method_option :months, type: :numeric, banner: "N",
                             desc: "Adopters who last adopted more than N months ago are created inactive " \
                                   "(default: active_months in the config file, or 24)"
      method_option :dry_run, type: :boolean, aliases: "-n",
                              desc: "Summarize what would happen without changing Givebutter or the database"
      method_option :report, type: :string, banner: "FILE",
                             desc: "Like --dry-run, and also write a CSV to FILE listing every adopter " \
                                   "and what the sync would do with them"
      method_option :verbose, type: :boolean,
                              desc: "Log each adopter as it is processed"
    end

    desc "full", "Sync every Shelterluv adopter into Givebutter"
    long_desc <<~DESC
      Reads every adopter from Shelterluv and every contact from Givebutter, then creates a Givebutter
      contact for each adopter whose email address isn't there yet.

      Adopters who adopted within the last --months months are created subscribed and tagged active.
      Older adopters are created unsubscribed and tagged inactive, so they exist in Givebutter but
      stay out of appeals. Adopters already in Givebutter are left alone.

      Each contact is created with a name and email. Its phone number and postal address are then
      added one at a time, so a value Givebutter rejects costs only that detail.

      With --report FILE, nothing is changed. Instead a CSV is written listing every adopter and what
      the sync would do with them, for review before a real run.

      With --force, contacts that giveluv previously created as inactive are re-subscribed and tagged
      active when the adopter now falls inside the window. Use it after widening --months.
    DESC
    sync_options
    method_option :force, type: :boolean,
                          desc: "Activate contacts giveluv created as inactive that now fall inside the window"
    def full = sync(:full)

    desc "incremental", "Sync Shelterluv adopters since the previous sync"
    long_desc <<~DESC
      Reads only the adopters who adopted since the previous sync began, and creates a Givebutter
      contact for each one whose email address isn't there yet. Run `giveluv full` once first.

      This doesn't notice an email address corrected in Shelterluv after the adoption; an occasional
      `giveluv full` picks those up.
    DESC
    sync_options
    def incremental = sync(:incremental)

    desc "init", "Create the config file and the exclusion list"
    def init
      FileUtils.mkdir_p(paths.config_dir)
      create_file(paths.config_file, Config::TEMPLATE, mode: 0o600)
      create_file(paths.exclusions_file, Exclusions::TEMPLATE, mode: 0o644)
    end

    desc "status", "Show the last sync and where giveluv keeps its files"
    def status
      Store.open(paths.database_file) do |store|
        say "Last sync    #{describe_run(store.last_run)}"
        counts = store.contact_counts
        say "Created      #{number(counts['active'])} active, #{number(counts['inactive'])} inactive"
      end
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

    def sync(mode)
      config = load_config
      report = build_report(config)
      result = Store.open(paths.database_file) { |store| build_sync(mode, config, store, report).call }
      summarize(result)
      write_report(report)
      return if result.success?

      raise Thor::Error, "#{count(result.failures.size, 'adopter', 'adopters')} failed; see the warnings above."
    rescue Giveluv::Error => e
      raise Thor::Error, e.message
    end

    def build_sync(mode, config, store, report)
      Sync.new(
        shelterluv: Shelterluv::Client.new(api_key: config.shelterluv_api_key, base_url: config.shelterluv_url),
        givebutter: Givebutter::Client.new(api_key: config.givebutter_api_key, base_url: config.givebutter_url),
        store: store, config: config, mode: mode,
        exclusions: Exclusions.load(paths.exclusions_file),
        months: months(config), force: options[:force] == true,
        dry_run: options[:dry_run] == true || !report.nil?, report: report,
        logger: logger
      )
    end

    # A report is only built when --report names a file, and the file's
    # folder is checked up front rather than after the whole sync has run.
    def build_report(config)
      return nil if report_path.nil?

      folder = File.dirname(report_path)
      raise Thor::Error, "--report: no such folder #{folder}" unless File.directory?(folder)

      Report.new(months: months(config))
    end

    def write_report(report)
      return if report.nil?

      report.write(report_path)
      say ""
      say "Report written to #{report_path} (#{count(report.size, 'adopter', 'adopters')})"
    end

    def report_path
      options[:report] && File.expand_path(options[:report])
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

    def summarize(result)
      say headline(result)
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

    def headline(result)
      notes = []
      notes << "forced" if result.forced
      notes << "dry run, nothing was changed" if result.dry_run
      "#{result.mode.to_s.capitalize} sync#{" (#{notes.join('; ')})" unless notes.empty?}"
    end

    def since(result)
      result.since ? " since #{result.since.getutc.strftime('%Y-%m-%d %H:%M UTC')}" : ""
    end

    def describe_run(run)
      return "never" if run.nil?

      "#{run.mode}, #{run.started_at.getutc.strftime('%Y-%m-%d %H:%M UTC')}, #{run.months}-month window" \
        "#{', forced' if run.forced}"
    end

    def count(value, singular, plural)
      "#{number(value)} #{value == 1 ? singular : plural}"
    end

    def number(value)
      value.to_s.gsub(/(\d)(?=(\d{3})+\z)/, '\1,')
    end
  end
end
