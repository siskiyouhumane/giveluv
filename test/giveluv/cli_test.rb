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
      assert_match(/Created\s+1 active, 1 inactive/, out)
      assert_includes out, "(1 address)"
    end

    # -- full sync ---------------------------------------------------------

    def test_full_sync_creates_active_and_inactive_contacts
      stub_apis(adopters: [adopter(1, recent: true), adopter(2, recent: false)])

      out, err = giveluv("full")

      assert_empty err
      assert_includes out, "Full sync\n"
      assert_match(/Created active\s+1$/, out)
      assert_match(/Created inactive\s+1$/, out)
      assert_equal [
        { "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => "adopter1@example.com",
          "external_id" => "shelterluv-1", "email_subscription" => true, "tags" => ["giveluv-active"] },
        { "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => "adopter2@example.com",
          "external_id" => "shelterluv-2", "email_subscription" => false, "tags" => ["giveluv-inactive"] }
      ], @created
    end

    def test_full_sync_skips_existing_and_excluded_adopters
      stub_apis(adopters: [adopter(1, recent: true), adopter(2, recent: true), adopter(3, recent: true)],
                contacts: [contact(50, "ADOPTER1@example.com")])
      write_exclusions("adopter2@example.com  # asked us not to\n")

      out, = giveluv("full")

      assert_match(/Already in Givebutter\s+1$/, out)
      assert_match(/Excluded\s+1$/, out)
      assert_equal ["adopter3@example.com"], @created.map { |body| body["primary_email"] }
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
      assert_match(/Created active\s+1$/, out)
      assert_empty @created
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_force_activates_contacts_created_inactive_by_an_earlier_sync
      stub_apis(adopters: [adopter(1, recent: false)])
      giveluv("full")
      WebMock.reset!
      stub_apis(adopters: [adopter(1, recent: true)],
                contacts: [contact(9001, "adopter1@example.com", tags: ["giveluv-inactive"], subscribed: false)])
      stub_request(:put, "#{CONTACTS}/9001").to_return(json_response({}))
      stub_request(:post, "#{CONTACTS}/9001/tags/add").to_return(json_response({}))
      stub_request(:post, "#{CONTACTS}/9001/tags/remove").to_return(json_response({}))

      out, = giveluv("full", "--months", "48", "--force")

      assert_includes out, "Full sync (forced)"
      assert_match(/Activated\s+1$/, out)
      assert_requested :put, "#{CONTACTS}/9001", body: hash_including("email_opt_in" => true)
      assert_requested :post, "#{CONTACTS}/9001/tags/add", body: { tags: ["giveluv-active"] }
      assert_requested :post, "#{CONTACTS}/9001/tags/remove", body: { tags: ["giveluv-inactive"] }
      assert_match(/Created\s+1 active, 0 inactive/, giveluv("status").first)
    end

    # -- phone numbers and addresses ---------------------------------------

    def test_full_sync_adds_the_phone_number_and_address_after_creating_the_contact
      details = { "Phone" => "(530) 555-0100", "Street" => "12 Main St", "City" => "Yreka", "State" => "CA",
                  "Zip" => "96097" }
      stub_apis(adopters: [adopter(1, details, recent: true)])
      stub_request(:put, "#{CONTACTS}/9001").to_return(json_response({}))

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Phones added\s+1$/, out)
      assert_match(/Addresses added\s+1$/, out)
      assert_equal %w[first_name last_name primary_email external_id email_subscription tags], @created.first.keys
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

      assert_match(/Created active\s+1$/, out)
      assert_match(/Phones rejected\s+1$/, out)
      assert_match(/Failed\s+0$/, out)
      assert_includes err, "phone rejected: adopter1@example.com [Shelterluv 1]"
      assert_includes err, "Invalid phone."
    end

    def test_an_unusable_phone_number_is_counted_and_not_sent
      stub_apis(adopters: [adopter(1, { "Phone" => "555-0100" }, recent: true)])

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Created active\s+1$/, out)
      assert_match(/Phones unusable\s+1$/, out)
      assert_not_requested :put, /givebutter/
    end

    # -- report ------------------------------------------------------------

    def test_report_writes_a_csv_of_every_adopter_and_changes_nothing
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
      assert_includes out, "Full sync (dry run, nothing was changed)"
      assert_includes out, "Report written to #{path} (3 adopters)"
    end

    def test_report_makes_no_changes_to_givebutter_or_the_database
      stub_apis(adopters: [adopter(1, { "Phone" => "(530) 555-0100" }, recent: true)])

      giveluv("full", "--report", File.join(@home, "review.csv"))

      assert_empty @created
      assert_not_requested :put, /givebutter/
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_report_honours_force_and_months
      stub_apis(adopters: [adopter(1, recent: false)])
      giveluv("full")
      WebMock.reset!
      stub_apis(adopters: [adopter(1, recent: true)],
                contacts: [contact(9001, "adopter1@example.com", tags: ["giveluv-inactive"], subscribed: false)])
      path = File.join(@home, "review.csv")

      giveluv("full", "--months", "48", "--force", "--report", path)
      text = File.read(path, encoding: "UTF-8")

      assert_includes text, "Re-subscribe,Created unsubscribed earlier; adopted in the last 48 months"
      assert_not_requested :put, /givebutter/
      assert_match(/Created\s+0 active, 1 inactive/, giveluv("status").first)
    end

    def test_report_into_a_missing_folder_fails_before_contacting_either_service
      stub_apis(adopters: [])

      _, err = giveluv("full", "--report", File.join(@home, "nope", "review.csv"), exits: true)

      assert_includes err, "--report: no such folder #{File.join(@home, 'nope')}"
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
      assert_match(/Created active\s+1$/, out)
      assert_equal 1, @people_queries.size
      assert_in_delta started - Sync::OVERLAP, @people_queries.first.fetch("from").to_i, 120
    end

    def test_incremental_does_not_accept_force
      _, err = giveluv("incremental", "--force", exits: true)

      assert_match(/force/i, err)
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
      assert_match(/Created active\s+1$/, out)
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
