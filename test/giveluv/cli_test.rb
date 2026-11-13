# frozen_string_literal: true

require "test_helper"

module Giveluv
  # Drives the real command end to end. Only the two HTTP APIs are stubbed;
  # config files and the SQLite database live in a temporary XDG home.
  class CLITest < Minitest::Test
    PEOPLE = "https://new.shelterluv.com/api/v1/people"
    CONTACTS = "https://api.givebutter.com/v1/contacts"

    def setup
      @home = Dir.mktmpdir("giveluv-cli")
      @env = {
        "XDG_CONFIG_HOME" => File.join(@home, "config"),
        "XDG_STATE_HOME" => File.join(@home, "state"),
        "SHELTERLUV_API_KEY" => "sl-key",
        "GIVEBUTTER_API_KEY" => "gb-key"
      }
      @paths = Paths.new(env: @env)
      @created = []
    end

    def teardown
      super
      FileUtils.remove_entry(@home)
    end

    # -- init, version, status ---------------------------------------------

    def test_init_creates_a_private_config_file_and_an_exclusion_list
      out, = giveluv("init")

      assert_includes out, "Created  #{@paths.config_file}"
      assert_includes out, "Created  #{@paths.exclusions_file}"
      assert_equal Config::TEMPLATE, File.read(@paths.config_file)
      assert_equal Exclusions::TEMPLATE, File.read(@paths.exclusions_file)
      assert_equal 0o600, File.stat(@paths.config_file).mode & 0o777
    end

    def test_init_never_overwrites_existing_files
      giveluv("init")
      File.write(@paths.exclusions_file, "pat@example.com\n")

      out, = giveluv("init")

      assert_includes out, "Kept     #{@paths.exclusions_file}"
      assert_equal "pat@example.com\n", File.read(@paths.exclusions_file)
    end

    def test_version
      assert_equal "giveluv #{VERSION}\n", giveluv("version").first
      assert_equal "giveluv #{VERSION}\n", giveluv("--version").first
    end

    def test_status_before_any_sync
      out, = giveluv("status")

      assert_match(/Last sync\s+never/, out)
      assert_includes out, "#{@paths.config_file} (missing)"
      assert_includes out, @paths.database_file
    end

    def test_status_after_a_sync
      stub_apis(adopters: [adopter(1, recent: true), adopter(2, recent: false)])
      write_exclusions("someone@example.com\n")
      giveluv("full", "--months", "36")

      out, = giveluv("status")

      assert_match(/Last sync\s+full, \d{4}-\d\d-\d\d \d\d:\d\d UTC, 36-month window/, out)
      assert_includes out, "(1 address)"
    end

    # -- full sync ---------------------------------------------------------

    def test_full_sync_creates_active_and_inactive_contacts
      stub_apis(adopters: [adopter(1, recent: true), adopter(2, recent: false)])

      out, err = giveluv("full")

      assert_empty err
      assert_includes out, "Full sync\n"
      assert_match(/Created subscribed\s+1$/, out)
      assert_match(/Created unsubscribed\s+1$/, out)
      assert_equal [
        { "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => "adopter1@example.com",
          "email_subscription" => true, "tags" => ["giveluv"] },
        { "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => "adopter2@example.com",
          "email_subscription" => false, "tags" => ["giveluv"] }
      ], @created
    end

    def test_full_sync_skips_existing_and_excluded_adopters
      stub_apis(adopters: [adopter(1, recent: true), adopter(2, recent: true), adopter(3, recent: true)],
                contacts: [contact(50, "ADOPTER1@example.com")])
      write_exclusions("adopter2@example.com  # asked us not to\n")

      out, = giveluv("full")

      assert_match(/Left alone \(untagged\)\s+1$/, out)
      assert_match(/Excluded\s+1$/, out)
      assert_equal(["adopter3@example.com"], @created.map { |body| body["primary_email"] })
    end

    def test_months_moves_the_cutoff_sent_to_shelterluv
      stub_apis(adopters: [])

      giveluv("full", "--months", "36")

      expected = (Time.now.utc.to_datetime << 36).to_time.to_i
      froms = @people_queries.filter_map { |query| query["from"]&.to_i }

      assert_equal 1, froms.size
      assert_in_delta expected, froms.first, 120
    end

    def test_months_falls_back_to_the_config_file
      write_config("active_months: 60\n")
      stub_apis(adopters: [])

      out, = giveluv("full")

      assert_includes out, "Active window    60 months"
    end

    def test_months_must_be_a_positive_whole_number
      stub_apis(adopters: [])

      ["0", "1.5"].each do |value|
        _, err = giveluv("full", "--months", value, exits: true)

        assert_includes err, "--months must be a positive whole number"
      end
      assert_not_requested :get, CONTACTS, query: hash_including({})
    end

    def test_dry_run_reports_without_writing_anything
      stub_apis(adopters: [adopter(1, recent: true)])

      out, = giveluv("full", "--dry-run")

      assert_includes out, "Full sync (dry run, nothing was changed)"
      assert_match(/Created subscribed\s+1$/, out)
      assert_empty @created
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_full_sync_refreshes_tagged_contacts_and_leaves_untagged_ones_alone
      stub_apis(adopters: [adopter(1, { "Phone" => "(530) 555-0100" }, recent: true),
                           adopter(2, { "Phone" => "(530) 555-0101" }, recent: true)],
                contacts: [contact(50, "adopter1@example.com", tags: ["giveluv"]), contact(51, "adopter2@example.com")])
      stub_request(:put, "#{CONTACTS}/50").to_return(json_response({}))

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Updated \(tagged\)\s+1$/, out)
      assert_match(/Left alone \(untagged\)\s+1$/, out)
      assert_requested :put, "#{CONTACTS}/50",
                       body: hash_including("phones" => [{ "value" => "+15305550100", "is_primary" => true }])
      assert_not_requested :put, "#{CONTACTS}/51"
      assert_empty @created
    end

    # -- phone numbers and addresses ---------------------------------------

    def test_full_sync_adds_the_phone_number_and_address_after_creating_the_contact
      details = { "Phone" => "(530) 555-0100", "Street" => "12 Main St", "City" => "Yreka", "State" => "CA",
                  "Zip" => "96097" }
      stub_apis(adopters: [adopter(1, details, recent: true)])
      stub_request(:put, "#{CONTACTS}/9001").to_return(json_response({}))

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Phones set\s+1$/, out)
      assert_match(/Addresses set\s+1$/, out)
      assert_equal %w[first_name last_name primary_email email_subscription tags], @created.first.keys
      assert_requested(:put, "#{CONTACTS}/9001") do |request|
        body = JSON.parse(request.body)
        body["phones"] == [{ "value" => "+15305550100", "is_primary" => true }] && body["sms_opt_in"] == false
      end
      assert_requested(:put, "#{CONTACTS}/9001") do |request|
        JSON.parse(request.body).dig("addresses", 0)&.values_at("address_1", "zipcode", "country") ==
          ["12 Main St", "96097", "US"]
      end
    end

    def test_a_rejected_phone_number_is_a_warning_and_the_sync_still_succeeds
      stub_apis(adopters: [adopter(1, { "Phone" => "530-555-0100" }, recent: true)])
      stub_request(:put, "#{CONTACTS}/9001").to_return(json_response({ "message" => "Invalid phone." }, status: 422))

      out, err = giveluv("full")

      assert_match(/Created subscribed\s+1$/, out)
      assert_match(/Phones rejected\s+1$/, out)
      assert_match(/Failed\s+0$/, out)
      assert_includes err, "phone rejected: adopter1@example.com [Shelterluv 1]"
      assert_includes err, "Invalid phone."
    end

    def test_an_unusable_phone_number_is_counted_and_not_sent
      stub_apis(adopters: [adopter(1, { "Phone" => "555-0100" }, recent: true)])

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Created subscribed\s+1$/, out)
      assert_match(/Phones unusable\s+1$/, out)
      assert_not_requested :put, /givebutter/
    end

    # -- report ------------------------------------------------------------

    def test_report_writes_a_csv_of_every_adopter
      stub_apis(adopters: [adopter(1, { "Phone" => "(530) 555-0100" }, recent: true), adopter(2, recent: false),
                           adopter(3, recent: true)],
                contacts: [contact(50, "adopter3@example.com")])
      path = File.join(@home, "review.csv")

      out, = giveluv("full", "--report", path)
      table = CSV.parse(File.read(path, encoding: "UTF-8").delete_prefix(Report::BYTE_ORDER_MARK), headers: true)

      assert_equal Report::HEADERS, table.headers
      assert_equal ["Create, subscribed", "Create, unsubscribed", "Skip"], table["Action"]
      assert_equal %w[adopter1@example.com adopter2@example.com adopter3@example.com], table["Email"]
      assert_equal ["(530) 555-0100", nil, nil], table["Phone"]
      assert_equal [nil, nil, "50"], table["Givebutter ID"]
      assert_includes out, "Report written to #{path} (3 adopters)"
    end

    def test_report_makes_no_changes_to_givebutter_or_the_database
      stub_apis(adopters: [adopter(1, { "Phone" => "(530) 555-0100" }, recent: true)])

      out, = giveluv("full", "--report", File.join(@home, "review.csv"))

      assert_includes out, "Full sync (dry run, nothing was changed)"
      assert_empty @created
      assert_not_requested :put, /givebutter/
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_report_into_a_missing_folder_fails_before_contacting_either_service
      stub_apis(adopters: [])

      _, err = giveluv("full", "--report", File.join(@home, "nope", "review.csv"), exits: true)

      assert_includes err, "Can't write to #{File.join(@home, 'nope')}: no such folder"
      assert_not_requested :get, CONTACTS, query: hash_including({})
    end

    def test_verbose_logs_each_adopter_to_stderr
      stub_apis(adopters: [adopter(1, recent: true)])

      _, err = giveluv("full", "--verbose")

      assert_includes err, "created_active: adopter1@example.com [Shelterluv 1]"
    end

    # -- incremental sync --------------------------------------------------

    def test_incremental_refuses_to_run_before_a_full_sync
      stub_apis(adopters: [])

      _, err = giveluv("incremental", exits: true)

      assert_includes err, "Run `giveluv full` first."
    end

    def test_incremental_asks_shelterluv_only_for_adopters_since_the_last_sync
      stub_apis(adopters: [])
      giveluv("full")
      started = Time.now.to_i
      WebMock.reset!
      stub_apis(adopters: [adopter(7, recent: true)])

      out, = giveluv("incremental")

      assert_includes out, "Incremental sync\n"
      assert_match(/Created subscribed\s+1$/, out)
      assert_equal 1, @people_queries.size
      assert_in_delta started - Sync::OVERLAP, @people_queries.first.fetch("from").to_i, 120
    end

    # -- review from exported files ----------------------------------------

    def test_review_writes_the_report_from_exports_without_api_keys
      @env["SHELTERLUV_API_KEY"] = @env["GIVEBUTTER_API_KEY"] = nil
      write_exports(people: [[recent, "SISK-P-1", "Pat Adopter", "(530) 555-0100", "pat@example.com"],
                             [old, "SISK-P-2", "Sam Adopter", nil, "sam@example.com"],
                             [recent, "SISK-P-3", "Known Donor", nil, "known@example.com"]],
                    contacts: [["50", "Known", "Donor", "KNOWN@example.com"]])
      path = File.join(@home, "review.csv")

      out, err = giveluv("review", path, "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files)
      table = CSV.parse(File.read(path, encoding: "UTF-8").delete_prefix(Report::BYTE_ORDER_MARK), headers: true)

      assert_empty err
      assert_includes out, "Review from exported files (dry run, nothing was changed)"
      assert_match(/Givebutter\s+2 contacts/, out)
      assert_equal ["Create, subscribed", "Create, unsubscribed", "Skip"], table["Action"]
      assert_equal ["(530) 555-0100", nil, nil], table["Phone"]
      assert_equal [nil, nil, "50"], table["Givebutter ID"]
    end

    def test_review_without_a_report_file_prints_only_the_summary
      write_exports(people: [[recent, "SISK-P-1", "Pat Adopter", nil, "pat@example.com"]], contacts: [])

      out, = giveluv("review", "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files)

      assert_match(/Created subscribed\s+1$/, out)
      refute_includes out, "Report written"
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_review_honours_months_and_the_exclusion_list
      write_exports(people: [[old, "SISK-P-1", "Pat Adopter", nil, "pat@example.com"],
                             [recent, "SISK-P-2", "Sam Adopter", nil, "sam@example.com"]], contacts: [])
      write_exclusions("sam@example.com\n")

      out, = giveluv("review", "--months", "48", "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files)

      assert_includes out, "Active window    48 months"
      assert_match(/Created subscribed\s+1$/, out)
      assert_match(/Excluded\s+1$/, out)
    end

    def test_review_reports_a_missing_column_without_a_backtrace
      write_exports(people: [], contacts: [])
      File.write(@givebutter_files.first, "Name,Email\n")

      _, err = giveluv("review", "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files, exits: true)

      assert_includes err, "#{@givebutter_files.first} has no Givebutter Contact ID"
      refute_includes err, ".rb:"
    end

    def test_review_can_split_the_result_into_an_import_file_and_a_report_of_the_rest
      write_exports(people: [[recent, "SISK-P-1", "Pat Adopter", "(530) 555-0100", "pat@example.com"],
                             [recent, "SISK-P-2", "Known Donor", nil, "known@example.com"],
                             [recent, "SISK-P-3", "No Email", nil, nil]],
                    contacts: [["50", "Known", "Donor", "known@example.com"]])
      import_path = File.join(@home, "import.csv")
      report_path = File.join(@home, "rest.csv")

      out, = giveluv("review", report_path, "--import", import_path,
                     "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files)
      import = CSV.parse(File.read(import_path, encoding: "bom|utf-8"), headers: true)
      rest = CSV.parse(File.read(report_path).delete_prefix(Report::BYTE_ORDER_MARK), headers: true)

      assert_includes out, "Import file written to #{import_path} (1 contact)"
      assert_includes out, "Report written to #{report_path} (2 adopters)"
      assert_equal Givebutter::ImportFile::HEADERS, import.headers
      assert_equal([["Pat", "Adopter", "pat@example.com", "+15305550100", "yes"]],
                   import.map do |row|
                     row.values_at("First Name", "Last Name", "Primary Email", "Primary Phone Number",
                                   "Email Subscription Status")
                   end)
      assert_equal %w[Skip Skip], rest["Action"]
    end

    def test_emails_only_trims_the_import_file_to_names_emails_and_required_fields
      write_exports(people: [[recent, "SISK-P-1", "Pat Adopter", "(530) 555-0100", "pat@example.com"]], contacts: [])
      path = File.join(@home, "import.csv")

      giveluv("review", "--import", path, "--emails-only", "--shelterluv", @shelterluv_file,
              "--givebutter", *@givebutter_files)
      import = CSV.parse(File.read(path, encoding: "bom|utf-8"), headers: true)

      assert_equal Givebutter::ImportFile::HEADERS - Givebutter::ImportFile::DETAIL_HEADERS, import.headers
      assert_equal ["pat@example.com"], import["Primary Email"]
    end

    def test_an_import_file_alone_implies_a_dry_run
      stub_apis(adopters: [adopter(1, recent: true)])
      path = File.join(@home, "import.csv")

      out, = giveluv("full", "--import", path)

      assert_includes out, "Full sync (dry run, nothing was changed)"
      assert_includes out, "Import file written to #{path} (1 contact)"
      assert_equal ["adopter1@example.com"],
                   CSV.parse(File.read(path, encoding: "bom|utf-8"), headers: true)["Primary Email"]
      assert_empty @created
    end

    def test_review_requires_both_export_options
      _, err = giveluv("review", exits: true)

      assert_match(/shelterluv/, err)
    end

    # -- failures ----------------------------------------------------------

    def test_a_missing_api_key_is_reported_without_a_backtrace
      @env["GIVEBUTTER_API_KEY"] = nil

      _, err = giveluv("full", exits: true)

      assert_includes err, "Missing givebutter_api_key. Set GIVEBUTTER_API_KEY"
      refute_includes err, ".rb:"
    end

    def test_api_keys_can_come_from_the_config_file
      @env["SHELTERLUV_API_KEY"] = nil
      @env["GIVEBUTTER_API_KEY"] = nil
      write_config("shelterluv_api_key: sl-from-file\ngivebutter_api_key: gb-from-file\n")
      stub_apis(adopters: [])

      giveluv("full")

      assert_requested :get, PEOPLE, query: hash_including({}), headers: { "Authorization" => "Bearer sl-from-file" },
                                     times: 2
      assert_requested :get, CONTACTS, query: hash_including({}), headers: { "Authorization" => "Bearer gb-from-file" }
    end

    def test_a_readable_config_file_draws_a_warning
      write_config("active_months: 24\n", mode: 0o644)
      stub_apis(adopters: [])

      _, err = giveluv("full")

      assert_includes err, "chmod 600 #{@paths.config_file}"
    end

    def test_a_rejected_api_key_stops_the_sync
      stub_request(:get, CONTACTS).with(query: hash_including({}))
                                  .to_return(json_response({ "message" => "Unauthenticated." }, status: 401))

      _, err = giveluv("full", exits: true)

      assert_includes err, "Givebutter responded with HTTP 401: Unauthenticated."
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_a_rejected_contact_is_reported_and_exits_nonzero_after_finishing
      stub_apis(adopters: [adopter(1, recent: true), adopter(2, recent: true)])
      stub_request(:post, CONTACTS).with(body: hash_including("primary_email" => "adopter1@example.com"))
                                   .to_return(json_response({ "message" => "The name is required." }, status: 422))

      out, err = giveluv("full", exits: true)

      assert_match(/Failed\s+1$/, out)
      assert_match(/Created subscribed\s+1$/, out)
      assert_includes err, "failed: adopter1@example.com [Shelterluv 1]"
      assert_includes err, "The name is required."
      assert_includes err, "1 adopter failed"
    end

    private

    # Runs `giveluv` with the test environment and returns [stdout, stderr].
    # Pass `exits: true` when the command is expected to exit with an error.
    def giveluv(*arguments, exits: false)
      capture_io do
        with_env(@env) do
          exits ? assert_raises(SystemExit) { CLI.start(arguments) } : CLI.start(arguments)
        end
      end
    end

    def write_config(text, mode: 0o600)
      FileUtils.mkdir_p(@paths.config_dir)
      File.write(@paths.config_file, text)
      File.chmod(mode, @paths.config_file)
    end

    def write_exclusions(text)
      FileUtils.mkdir_p(@paths.config_dir)
      File.write(@paths.exclusions_file, text)
    end

    def recent = Time.now.utc - (30 * 86_400)
    def old = Time.now.utc - (3 * 365 * 86_400)

    # Writes a Shelterluv custom report and Givebutter people and company
    # exports into the temporary home, in the columns the real exports use.
    def write_exports(people:, contacts:)
      headers = ["Date Created", "Person ID", "Name", "Primary Phone", "Primary Email"]
      @shelterluv_file = TestSupport::Xlsx.write(File.join(@home, "adopters.xlsx"), [headers, *people])
      @givebutter_files = [File.join(@home, "contacts.csv"), File.join(@home, "companies.csv")]
      CSV.open(@givebutter_files[0], "w") do |csv|
        csv << ["Givebutter Contact ID", "First Name", "Last Name", "Primary Email", "Additional Emails", "Tags",
                "Engage Email Subscribed"]
        contacts.each { |id, first, last, email| csv << [id, first, last, email, "", "", "TRUE"] }
      end
      CSV.open(@givebutter_files[1], "w") do |csv|
        csv << ["Givebutter Contact ID", "Company Name", "Point Of Contact Primary Email",
                "Point Of Contact Additional Emails", "Primary Email", "Additional Emails", "Tags",
                "Engage Email Subscribed"]
        csv << ["77", "Acme Pet Supply", "", "", "hello@acme.example", "", "donor", "FALSE"]
      end
    end

    # `extra` adds or overrides fields on the Shelterluv record, such as "Phone".
    def adopter(number, extra = {}, recent:)
      record = { "Internal-ID" => number.to_s, "Firstname" => "Pat", "Lastname" => "Adopter",
                 "Email" => "adopter#{number}@example.com" }
      { recent: recent, record: record.merge(extra) }
    end

    def contact(id, email, tags: [], subscribed: true)
      { "id" => id, "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => email,
        "emails" => [], "tags" => tags, "is_email_subscribed" => subscribed }
    end

    # Stubs both APIs. Shelterluv returns every adopter, or only the recent
    # ones when asked with `from`. Givebutter lists `contacts` and accepts
    # new ones, recording each request body in @created.
    def stub_apis(adopters:, contacts: [])
      @people_queries = []
      stub_request(:get, PEOPLE).with(query: hash_including({})).to_return do |request|
        query = URI.decode_www_form(request.uri.query.to_s).to_h
        @people_queries << query
        people = adopters.select { |entry| entry[:recent] || !query.key?("from") }.map { |entry| entry[:record] }
        json_response({ "success" => 1, "people" => people, "has_more" => false })
      end
      stub_request(:get, CONTACTS).with(query: hash_including({}))
                                  .to_return(json_response({ "data" => contacts, "links" => { "next" => nil } }))
      stub_request(:post, CONTACTS).to_return do |request|
        @created << JSON.parse(request.body)
        json_response(contact(9000 + @created.size, @created.last["primary_email"]))
      end
    end
  end
end
