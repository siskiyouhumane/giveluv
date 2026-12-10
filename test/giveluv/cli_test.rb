# frozen_string_literal: true

require "test_helper"

module Giveluv
  # Drives the real command end to end. Only the two HTTP APIs are stubbed;
  # config files and the SQLite database live in a temporary XDG home.
  class CLITest < Minitest::Test
    PEOPLE = "https://new.shelterluv.com/api/v1/people"
    CONTACTS = "https://api.givebutter.com/v1/contacts"
    TRANSACTIONS = "https://api.givebutter.com/v1/transactions"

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
      @noted = []
      stub_notes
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
      stub_apis(people: [adopter(1, recent: true), adopter(2, recent: false)])
      write_exclusions("someone@example.com\n")
      giveluv("full")

      out, = giveluv("status")

      assert_match(/Last sync\s+full, \d{4}-\d\d-\d\d \d\d:\d\d UTC$/m, out)
      assert_includes out, "(1 address)"
    end

    # -- full sync ---------------------------------------------------------

    def test_full_sync_creates_everyone_subscribed_with_attributes_as_tags
      attributes = [{ "Internal-ID" => "9", "AttributeName" => "Foster", "Publish" => "No" }]
      stub_apis(people: [adopter(1, { "Attributes" => attributes }, recent: true), adopter(2, recent: false),
                         person(3)])

      out, err = giveluv("full")

      assert_empty err
      assert_includes out, "Full sync\n"
      assert_match(/Created\s+3$/, out)
      assert_equal [
        { "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => "adopter1@example.com",
          "email_subscription" => true, "tags" => ["Foster"] },
        { "first_name" => "Pat", "last_name" => "Adopter", "primary_email" => "adopter2@example.com",
          "email_subscription" => true, "tags" => [] },
        { "first_name" => "Pat", "last_name" => "Person", "primary_email" => "person3@example.com",
          "email_subscription" => true, "tags" => [] }
      ], @created
      assert_equal([%w[limit offset]], @people_queries.map { |query| query.keys.sort })
    end

    def test_full_sync_leaves_complete_contacts_alone_and_skips_excluded_people
      stub_apis(people: [adopter(1, recent: true), adopter(2, recent: true), adopter(3, recent: true)],
                contacts: [contact(50, "ADOPTER1@example.com")])
      write_exclusions("adopter2@example.com  # asked us not to\n")

      out, = giveluv("full")

      assert_match(/Already complete\s+1$/, out)
      assert_match(/Excluded\s+1$/, out)
      assert_empty @tagged
      assert_equal(["adopter3@example.com"], @created.map { |body| body["primary_email"] })
    end

    def test_dry_run_reports_without_writing_anything
      stub_apis(people: [adopter(1, recent: true)])

      out, = giveluv("full", "--dry-run")

      assert_includes out, "Full sync (dry run, nothing was changed)"
      assert_match(/Created\s+1$/, out)
      assert_empty @created
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_full_sync_adds_what_existing_contacts_lack_under_their_own_names
      stub_apis(people: [adopter(1, { "Phone" => "(530) 555-0100" }, recent: true),
                         adopter(2, { "Phone" => "(530) 555-0101" }, recent: true)],
                contacts: [contact(50, "adopter1@example.com", tags: ["Donor"]),
                           contact(51, "adopter2@example.com", first_name: "Chris", last_name: "Donor")])
      stub_request(:put, %r{#{CONTACTS}/5\d}).to_return(json_response({}))

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Updated\s+2$/, out)
      assert_requested :put, "#{CONTACTS}/50", body: {
        "first_name" => "Pat", "last_name" => "Adopter", "phones" => [{ "value" => "+15305550100",
                                                                        "is_primary" => true }]
      }
      assert_requested :put, "#{CONTACTS}/51", body: {
        "first_name" => "Chris", "last_name" => "Donor", "phones" => [{ "value" => "+15305550101",
                                                                        "is_primary" => true }]
      }
      assert_empty @tagged
      assert_empty @created
    end

    def test_full_sync_leaves_a_contact_that_already_has_everything_alone
      stub_apis(people: [adopter(3, { "Phone" => "(530) 555-0102" }, recent: true)],
                contacts: [contact(52, "adopter3@example.com", tags: ["Donor"], phones: ["530-555-0102"])])

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Already complete\s+1$/, out)
      assert_match(/Phones already there\s+1$/, out)
      assert_not_requested :put, /givebutter/
      assert_not_requested :post, /givebutter/
    end

    # -- phone numbers and addresses ---------------------------------------

    def test_full_sync_adds_the_phone_number_and_address_after_creating_the_contact
      details = { "Phone" => "(530) 555-0100", "Street" => "12 Main St", "City" => "Yreka", "State" => "CA",
                  "Zip" => "96097" }
      stub_apis(people: [adopter(1, details, recent: true)])
      stub_request(:put, "#{CONTACTS}/9001").to_return(json_response({}))

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Phones added\s+1$/, out)
      assert_match(/Addresses added\s+1$/, out)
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
      stub_apis(people: [adopter(1, { "Phone" => "530-555-0100" }, recent: true)])
      stub_request(:put, "#{CONTACTS}/9001").to_return(json_response({ "message" => "Invalid phone." }, status: 422))

      out, err = giveluv("full")

      assert_match(/Created\s+1$/, out)
      assert_match(/Phones rejected\s+1$/, out)
      assert_match(/Failed\s+0$/, out)
      assert_includes err, "phone rejected: adopter1@example.com [Shelterluv 1]"
      assert_includes err, "Invalid phone."
    end

    def test_an_unusable_phone_number_is_counted_and_not_sent
      stub_apis(people: [adopter(1, { "Phone" => "555-0100" }, recent: true)])

      out, err = giveluv("full")

      assert_empty err
      assert_match(/Created\s+1$/, out)
      assert_match(/Phones unusable\s+1$/, out)
      assert_not_requested :put, /givebutter/
    end

    # -- report ------------------------------------------------------------

    def test_report_writes_a_csv_of_every_person
      stub_apis(people: [adopter(1, { "Phone" => "(530) 555-0100" }, recent: true), adopter(2, recent: false),
                         adopter(3, recent: true), adopter(4, recent: true)],
                contacts: [contact(50, "adopter3@example.com", first_name: "Chris", last_name: "Donor"),
                           contact(51, "adopter4@example.com", tags: ["giveluv"], phones: [])])
      path = File.join(@home, "review.csv")

      out, = giveluv("full", "--report", path)
      table = CSV.parse(File.read(path, encoding: "UTF-8").delete_prefix(Report::BYTE_ORDER_MARK), headers: true)

      assert_equal Report::HEADERS, table.headers
      assert_equal %w[Create Create Skip Skip], table["Action"]
      assert_equal ["(530) 555-0100", nil, nil, nil], table["Phone"]
      assert_equal [nil, nil, nil, nil], table["Tags to add"]
      assert_equal([[nil, nil], [nil, nil], ["50", "Chris Donor"], ["51", "Pat Adopter"]],
                   table.map { |row| row.values_at("Givebutter ID", "Givebutter name") })
      assert_includes out, "Report written to #{path} (4 people)"
    end

    def test_report_makes_no_changes_to_givebutter_or_the_database
      stub_apis(people: [adopter(1, { "Phone" => "(530) 555-0100" }, recent: true)])

      out, = giveluv("full", "--report", File.join(@home, "review.csv"))

      assert_includes out, "Full sync (dry run, nothing was changed)"
      assert_empty @created
      assert_not_requested :put, /givebutter/
      assert_not_requested :post, /givebutter/
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_report_into_a_missing_folder_fails_before_contacting_either_service
      stub_apis(people: [])

      _, err = giveluv("full", "--report", File.join(@home, "nope", "review.csv"), exits: true)

      assert_includes err, "Can't write to #{File.join(@home, 'nope')}: no such folder"
      assert_not_requested :get, CONTACTS, query: hash_including({})
    end

    def test_verbose_logs_each_person_to_stderr
      stub_apis(people: [adopter(1, recent: true)])

      _, err = giveluv("full", "--verbose")

      assert_includes err, "created: adopter1@example.com [Shelterluv 1]"
    end

    # -- incremental sync --------------------------------------------------

    def test_incremental_refuses_to_run_before_a_full_sync
      stub_apis(people: [])

      _, err = giveluv("incremental", exits: true)

      assert_includes err, "Run `giveluv full` first."
    end

    def test_incremental_asks_shelterluv_only_for_people_added_or_adopting_since_the_last_sync
      stub_apis(people: [])
      giveluv("full")
      started = Time.now.to_i
      WebMock.reset!
      stub_apis(people: [adopter(7, recent: true)])

      out, = giveluv("incremental")

      assert_includes out, "Incremental sync\n"
      assert_match(/Created\s+1$/, out)
      assert_equal 1, @created.size
      froms = @people_queries.map { |query| query.fetch("from").to_i }

      assert_equal 2, froms.size
      froms.each { |from| assert_in_delta started - Sync::OVERLAP, from, 120 }
    end

    def test_incremental_looks_the_people_up_by_email_and_leaves_a_note_on_each_contact_made
      stub_apis(people: [])
      giveluv("full")
      WebMock.reset!
      stub_apis(people: [adopter(7, recent: true)])

      out, = giveluv("incremental")

      assert_match(/Givebutter\s+0 contacts found by email$/, out)
      assert_equal "adopter7@example.com", @contact_queries.last["email"]
      assert_equal([[9001, "note"]], @noted.map { |id, body| [id, body["type"]] })
      assert_includes @noted.first.last["note"], "Shelterluv incremental sync"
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
      assert_equal %w[Create Create Skip], table["Action"]
      assert_equal ["(530) 555-0100", nil, nil], table["Phone"]
      assert_equal [nil, nil, "50"], table["Givebutter ID"]
    end

    def test_review_without_a_report_file_prints_only_the_summary
      write_exports(people: [[recent, "SISK-P-1", "Pat Adopter", nil, "pat@example.com"]], contacts: [])

      out, = giveluv("review", "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files)

      assert_match(/Created\s+1$/, out)
      refute_includes out, "Report written"
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_review_honours_the_exclusion_list
      write_exports(people: [[old, "SISK-P-1", "Pat Adopter", nil, "pat@example.com"],
                             [recent, "SISK-P-2", "Sam Adopter", nil, "sam@example.com"]], contacts: [])
      write_exclusions("sam@example.com\n")

      out, = giveluv("review", "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files)

      assert_match(/Created\s+1$/, out)
      assert_match(/Excluded\s+1$/, out)
    end

    def test_review_reports_a_missing_column_without_a_backtrace
      write_exports(people: [], contacts: [])
      File.write(@givebutter_files.first, "Name,Email\n")

      _, err = giveluv("review", "--shelterluv", @shelterluv_file, "--givebutter", *@givebutter_files, exits: true)

      assert_includes err, "#{@givebutter_files.first} is missing the Givebutter Contact ID"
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
      assert_includes out, "Report written to #{report_path} (2 people)"
      assert_equal ImportFile::HEADERS, import.headers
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

      assert_equal ImportFile::HEADERS - ImportFile::DETAIL_HEADERS, import.headers
      assert_equal ["pat@example.com"], import["Primary Email"]
    end

    def test_an_import_file_alone_implies_a_dry_run
      stub_apis(people: [adopter(1, recent: true)])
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

    # -- recording Shelterluv donations -------------------------------------

    def test_donations_counts_each_transaction_and_its_donor
      out, err = record_donations

      assert_empty err
      assert_includes out, "Shelterluv donations\n"
      assert_match(/Shelterluv\s+5 donations$/, out)
      assert_match(/Created\s+1$/, out)
      assert_match(/Already complete\s+1$/, out)
      assert_match(/Duplicate email\s+0\n\s+Repeat donor \(counted above; gift recorded\)\s+3\n/, out)
    end

    def test_donations_records_each_gift_once_and_leaves_a_refunded_one_out
      out, = record_donations

      assert_match(/Gifts recorded\s+3$/, out)
      assert_match(/Gifts already in Givebutter\s+1$/, out)
      assert_match(/Gifts refunded, not recorded\s+1$/, out)
      assert_match(/Gifts recorded, total\s+\$150\.00$/, out)
      assert_includes out, "Left out: 1 covered fee on top of a donation, not part of the gift ($1.03)"
      assert_match(/Last sync\s+import, /, giveluv("status").first)
    end

    def test_donations_sends_the_donation_the_day_the_method_and_the_shelterluv_transaction_id
      record_donations
      posted = @transactions.map do |t|
        t.values_at("contact_id", "amount", "method", "transacted_at", "external_id", "external_label",
                    "internal_note", "campaign_code")
      end

      assert_equal [[50, 25.0, "card", "2026-11-30T08:00:00Z", "SISK-T-11", "Shelterluv",
                     "Shelterluv #SISK-T-11: Monthly Donors; the donor also covered a card fee of $1.03", "YBLI3G"],
                    [50, 25.0, "card", "2026-11-30T08:00:00Z", "SISK-T-13", "Shelterluv",
                     "Shelterluv #SISK-T-13: Monthly Donors", "YBLI3G"],
                    [9001, 100.0, "check", "2026-11-30T08:00:00Z", "SISK-T-15", "Shelterluv",
                     "Shelterluv #SISK-T-15: General Donation; In memory of Moxie; check 3141", "YBLI3G"]], posted
    end

    def test_donations_creates_a_donor_without_an_email_by_name_and_leaves_one_note_a_donor
      record_donations

      assert_equal [{ "first_name" => "Chris", "last_name" => "Check", "tags" => [] }], @created
      assert_requested :put, "#{CONTACTS}/9001",
                       body: hash_including("addresses" => [hash_including("city" => "Weed")])
      assert_equal([[50, "giveluv"], [9001, "giveluv"]], @noted.map { |id, body| [id, body["subject"]] })
      assert_match(/Recorded 2 gifts totalling \$50\.00, made from 2026-11-30 to 2026-11-30\. Source records: /,
                   @noted.first.last["note"])
    end

    def test_donations_leaves_out_what_the_config_says_and_warns_of_a_refund_matching_nothing
      write_config("campaign: YBLI3G\nignore_funds: [Grant (Development)]\nignore_donors: [SISK-P-1]\n" \
                   "ignore_transactions: [SISK-T-5]\n")
      stub_apis(people: [], contacts: [])
      stub_transactions
      path = write_donations([donation("SISK-T-1", 32_200, fund: "Grant (Development)"),
                              donation("SISK-T-2", 20, donor: "SISK-P-1"),
                              donation("SISK-T-3", 4.19, item: "Covered Fee Donation"),
                              donation("SISK-T-4", -50, item: "Refunded: Donation", type: "Refund"),
                              donation("SISK-T-5", 90, payment: "Check (88)")])

      out, err = giveluv("donations", path)

      assert_match(/Shelterluv\s+0 people$/, out)
      assert_equal ["Left out: 1 donation under a fund in ignore_funds ($32,200.00)",
                    "Left out: 1 donation from a person in ignore_donors ($20.00)",
                    "Left out: 1 covered fee with no donation alongside ($4.19)",
                    "Left out: 1 donation named in ignore_transactions ($90.00)"],
                   out.lines(chomp: true).grep(/\ALeft out/)
      assert_includes err, "Warning: SISK-T-4, a refund of $50.00 to Pat Adopter on 2026-11-30, matches no donation " \
                           "in the report. If that donation is in Givebutter, remove it there."
      assert_empty @transactions
    end

    def test_shelterluv_donations_go_under_their_own_campaign_and_other_gifts_under_the_general_one
      write_config("campaign: YBLI3G\nshelterluv_campaign: JKZEDJ\n")
      stub_apis(people: [adopter(1, recent: true)], contacts: [])
      stub_transactions
      path = write_donations([donation("SISK-T-1", 25)])

      out, = giveluv("donations", path)
      giveluv("full", "--donations", write_donations([donation("SISK-T-2", 25)]))
      giveluv("donations", write_donations([donation("SISK-T-3", 25)]), "--campaign", "OTHER1")
      giveluv("mightycause", write_mightycause([["9", "Pat", "Adopter", "", "", "", "", "pat@example.com", "",
                                                 "$ 5.00", "12/01/2026", "", "Check"]]))

      assert_match(/Campaign the gifts go under\s+JKZEDJ$/, out)
      assert_equal(%w[JKZEDJ JKZEDJ OTHER1 YBLI3G], @transactions.map { |t| t["campaign_code"] })
    end

    def test_a_covered_fee_alone_is_recorded_as_a_gift_only_when_the_config_asks
      write_config("campaign: YBLI3G\ncovered_fees_alone: true\n")
      stub_apis(people: [], contacts: [contact(50, "pat@example.com")])
      stub_transactions

      out, = giveluv("donations", write_donations([donation("SISK-T-3", 4.19, item: "Covered Fee Donation")]))

      refute_includes out, "Left out"
      assert_equal([[50, 4.19, "Shelterluv #SISK-T-3: Monthly Donors; Covered Fee Donation"]],
                   @transactions.map { |t| t.values_at("contact_id", "amount", "internal_note") })
    end

    def test_donations_report_changes_nothing_and_lists_every_transaction
      path = File.join(@home, "review.csv")

      out, = record_donations("--report", path)
      rows = CSV.parse(File.read(path, encoding: "UTF-8").delete_prefix(Report::BYTE_ORDER_MARK), headers: true)

      assert_includes out, "Shelterluv donations (dry run, nothing was changed)"
      assert_empty @transactions + @created
      assert_equal %w[SISK-T-11 SISK-T-12 SISK-T-13 SISK-T-14 SISK-T-15], rows["Shelterluv ID"]
      assert_equal ["Record", "Already in Givebutter", "Record", "Refunded; not recorded", "Record"], rows["Gift"]
      assert_equal %w[$25.00 $25.00 $25.00 $25.00 $100.00], rows["Amount"]
      assert_equal "Same donor as an earlier person in this list; their gift is still recorded", rows["Reason"][2]
    end

    def test_donations_need_a_campaign_and_a_report_with_the_right_columns
      stub_apis(people: [], contacts: [])
      stub_transactions
      path = write_donations([donation("SISK-T-1", 25)])
      bad = TestSupport::Xlsx.write(File.join(@home, "people.xlsx"), [["Person ID", "Name"], ["SISK-P-1", "Pat"]])

      assert_includes giveluv("donations", path, exits: true).last, "Pass --campaign CODE"
      assert_includes giveluv("donations", bad, "--campaign", "YBLI3G", exits: true).last,
                      "people.xlsx is missing the Transaction ID, Transaction Date, Item Name, Donation Amount, " \
                      "Person First Name and Person Last Name columns."
      assert_includes giveluv("donations", exits: true).last, "Give at least one Shelterluv donations report"
      assert_empty @transactions
    end

    def test_a_full_sync_given_donations_syncs_the_people_and_then_records_the_gifts
      stub_apis(people: [adopter(1, recent: true)], contacts: [])
      stub_transactions
      path = write_donations([donation("SISK-T-1", 25, email: "adopter1@example.com"),
                              donation("SISK-T-2", 10, email: "adopter1@example.com")])

      out, err = giveluv("full", "--donations", path, "--campaign", "YBLI3G")

      assert_empty err
      assert_match(/\AFull sync\n.*Shelterluv\s+1 people, 2 donations$/m, out)
      assert_match(/Created\s+1$/, out)
      assert_match(/Repeat donor \(counted above; gift recorded\)\s+2$/, out)
      assert_match(/Gifts recorded, total\s+\$35\.00$/, out)
      assert_equal([[9001, 25.0], [9001, 10.0]], @transactions.map { |t| t.values_at("contact_id", "amount") })
    end

    def test_an_incremental_sync_given_donations_lists_every_contact_instead_of_looking_people_up
      stub_apis(people: [adopter(1, recent: true)], contacts: [contact(50, "pat@example.com")])
      stub_transactions
      giveluv("full")
      @contact_queries.clear

      path = write_donations([donation("SISK-T-1", 25)])

      out, = giveluv("incremental", "--donations", path, "--campaign", "YBLI3G")

      assert_match(/Givebutter\s+1 contacts$/, out)
      assert_match(/, 1 donation$/, out)
      refute(@contact_queries.any? { |query| query.key?("email") })
      assert_equal([[50, 25.0]], @transactions.map { |t| t.values_at("contact_id", "amount") })
    end

    # -- importing a Mightycause file --------------------------------------

    def test_mightycause_summarizes_every_row_of_the_file
      out, err = import_mightycause

      assert_empty err
      assert_includes out, "Mightycause import\n"
      assert_match(/Mightycause\s+5 people$/, out)
      assert_match(/Created\s+1$/, out)
      assert_match(/Updated\s+2$/, out)
      assert_match(/Anonymous donor\s+1\n\s+Duplicate email\s+0\n\s+Repeat donor .+ gift recorded\)\s+1\n/, out)
    end

    def test_mightycause_loads_a_check_donor_without_an_email_by_name
      stub_apis(people: [], contacts: [])
      stub_request(:put, %r{#{CONTACTS}/\d+}).to_return(json_response({}))
      stub_transactions
      path = write_mightycause([["7", "Chris", "Check", "3 Pine St", "Yreka", "CA", "96097", "", "", "$ 100.00",
                                 "12/01/2026", "", "Check"]])

      out, err = giveluv("mightycause", path, "--tag", "GT2026", "--campaign", "YBLI3G")

      assert_empty err
      assert_match(/Created\s+1$/, out)
      assert_match(/Gifts recorded\s+1$/, out)
      assert_equal [{ "first_name" => "Chris", "last_name" => "Check", "tags" => ["GT2026"] }], @created
      assert_equal([[9001, 100.0, "check"]], @transactions.map { |t| t.values_at("contact_id", "amount", "method") })
    end

    def test_mightycause_fills_blanks_and_lists_a_differing_phone_as_a_conflict
      out, = import_mightycause

      assert_match(/Phones differing \(conflict report\)\s+1$/, out)
      assert_match(/Phones already there\s+1$/, out)
      assert_match(/Addresses added\s+2$/, out)
      assert_requested :put, "#{CONTACTS}/50", body: {
        "first_name" => "Pat", "last_name" => "Adopter",
        "addresses" => [{ "address_1" => "12 Main St", "address_2" => nil, "city" => "Yreka", "state" => "CA",
                          "zipcode" => "96097", "country" => "US", "is_primary" => true }]
      }
      assert_not_requested :put, "#{CONTACTS}/50", body: /phones/
      assert_match(/Last sync\s+import, /, giveluv("status").first)
    end

    def test_mightycause_creates_new_donors_tagged_and_tags_matched_contacts
      import_mightycause

      assert_equal [[51, ["GT2026"]]], @tagged
      assert_equal [{ "first_name" => "New", "last_name" => "Donor", "primary_email" => "new@example.com",
                      "email_subscription" => true, "tags" => ["GT2026"] }], @created
    end

    def test_mightycause_records_every_gift_once_on_the_donors_contact
      out, = import_mightycause

      assert_match(/Gifts recorded\s+3$/, out)
      assert_match(/Gifts recorded, total\s+\$80\.00$/, out)
      assert_match(/Gifts already in Givebutter\s+1$/, out)
      assert_match(/Gifts not recorded, no contact\s+1$/, out)
      posted = @transactions.map { |t| t.values_at("contact_id", "amount", "method", "transacted_at", "internal_note") }

      assert_equal [[50, 10.0, "card", "2026-12-02T04:00:37Z", "Mightycause #1: North State Giving Tuesday 2026"],
                    [51, 20.0, "check", "2026-12-01T08:00:00Z", "Mightycause #2: North State Giving Tuesday 2026"],
                    [9001, 50.0, "ach", "2026-12-01T08:00:00Z", "Mightycause #5: North State Giving Tuesday 2026"]],
                   posted
      assert_equal(%w[YBLI3G YBLI3G YBLI3G], @transactions.map { |t| t["campaign_code"] })
    end

    def test_mightycause_refuses_to_record_gifts_without_a_campaign
      stub_apis(people: [])
      stub_transactions
      path = write_mightycause([["1", "New", "Donor", "", "", "", "", "new@example.com", "", "$ 10.00", "12/01/2026",
                                 "20:00:37", "Credit Card"]])

      _, err = giveluv("mightycause", path, exits: true)

      assert_includes err, "Gifts need a Givebutter campaign to go under. Pass --campaign CODE"
      assert_not_requested :post, /givebutter/
    end

    def test_mightycause_takes_the_campaign_from_the_config_file
      write_config("campaign: MRQOQO\n")
      stub_apis(people: [])
      stub_transactions
      path = write_mightycause([["1", "New", "Donor", "", "", "", "", "new@example.com", "", "$ 10.00", "12/01/2026",
                                 "20:00:37", "Credit Card"]])

      giveluv("mightycause", path)

      assert_equal(["MRQOQO"], @transactions.map { |t| t["campaign_code"] })
    end

    def test_mightycause_can_leave_the_gifts_out
      stub_apis(people: [])
      stub_transactions
      path = write_mightycause([["1", "New", "Donor", "", "", "", "", "new@example.com", "", "$ 10.00", "12/01/2026",
                                 "20:00:37", "Credit Card"]])

      out, = giveluv("mightycause", path, "--no-contributions")

      refute_includes out, "Gifts"
      assert_empty @transactions
      assert_not_requested :get, /transactions/
    end

    def test_mightycause_writes_the_conflict_report_next_to_the_file
      out, = import_mightycause
      path = File.join(@home, "Donations-conflicts.csv")
      table = CSV.parse(File.read(path, encoding: "UTF-8").delete_prefix(Report::BYTE_ORDER_MARK), headers: true)

      assert_includes out, "Conflict report written to #{path} (1 contact); review it, then run: giveluv apply #{path}"
      assert_equal Conflicts::HEADERS, table.headers
      columns = ["Givebutter ID", "Givebutter name", "Email", "New phone", "Givebutter phone", "New street",
                 "Source ID"]
      values = table.map { |row| row.values_at(*columns) }

      assert_equal [["50", "Pat Adopter", "pat@example.com", "(530) 555-0100", "(530) 555-0199", nil, "1"]], values
    end

    def test_mightycause_report_lists_every_row_with_what_the_contact_holds_now
      out, table = mightycause_report

      assert_includes out, "Mightycause import (dry run, nothing was changed)"
      assert_equal ["Update"], table["Action"]
      assert_equal([["$10.00", "2026-12-01", "Record", "24617235"]],
                   table.map { |row| row.values_at("Amount", "Gift date", "Gift", "Mightycause ID") })
      assert_equal ["GT2026"], table["Tags to add"]
      assert_equal ["Differs; see the conflict report", "(530) 555-0199"],
                   table.first.values_at("Phone change", "Givebutter phone")
      assert_equal ["Add", nil], table.first.values_at("Address change", "Givebutter address")
    end

    def test_mightycause_report_changes_nothing_but_still_writes_the_conflicts_where_asked
      out, = mightycause_report

      assert_includes out, "Conflict report written to #{File.join(@home, 'conflicts.csv')} (1 contact)"
      assert_not_requested :put, /givebutter/
      assert_not_requested :post, /givebutter/
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_mightycause_says_when_there_are_no_conflicts
      stub_apis(people: [])
      stub_transactions
      path = write_mightycause([["1", "New", "Donor", "", "", "", "", "new@example.com", ""]])
      stub_request(:put, %r{#{CONTACTS}/\d+}).to_return(json_response({}))

      out, = giveluv("mightycause", path, "--tag", "GT2026", "--campaign", "YBLI3G", "--dry-run")

      assert_includes out, "No phone numbers or addresses differ from Givebutter's; no conflict report written"
      refute_path_exists File.join(@home, "Donations-conflicts.csv")
    end

    def test_mightycause_needs_a_file
      _, err = giveluv("mightycause", exits: true)

      assert_includes err, "Give at least one Mightycause export to read"
    end

    def test_mightycause_reports_a_missing_column_without_a_backtrace
      stub_apis(people: [])
      path = File.join(@home, "donations.csv")
      CSV.open(path, "w") { |csv| csv << ["Tracking #", "Email"] << ["1", "pat@example.com"] }

      _, err = giveluv("mightycause", path, exits: true)

      assert_includes err, "is missing the Donor First Name and Donor Last Name columns"
      assert_includes err, "A Mightycause donations export must include these columns: Tracking #, Donor First Name"
      refute_includes err, ".rb:"
    end

    # -- applying a reviewed conflict report -------------------------------

    def test_apply_adds_the_phone_and_keeps_the_old_ones_when_the_contact_still_matches_the_report
      stub_contact(50, phones: ["+15305550199"])
      stub_request(:put, "#{CONTACTS}/50").to_return(json_response({}))
      path = write_conflicts([conflict_row(phone: "(530) 555-0100", givebutter_phone: "(530) 555-0199")])

      out, err = giveluv("apply", path)

      assert_empty err
      assert_match(/Apply conflict report\n\s+Rows\s+1\n/, out)
      assert_match(/Applied\s+1$/, out)
      assert_match(/Phones added \(old ones kept\)\s+1$/, out)
      assert_requested :put, "#{CONTACTS}/50", body: {
        "first_name" => "Pat", "last_name" => "Adopter",
        "phones" => [{ "value" => "+15305550100", "is_primary" => true }]
      }
      refute_path_exists File.join(@home, "conflicts-remaining.csv")
    end

    def test_apply_holds_back_a_contact_that_changed_and_writes_the_remaining_report
      stub_contact(50, phones: ["+15305550177"])
      path = write_conflicts([conflict_row(phone: "(530) 555-0100", givebutter_phone: "(530) 555-0199")])
      remaining = File.join(@home, "conflicts-remaining.csv")

      out, err = giveluv("apply", path)
      table = CSV.parse(File.read(remaining, encoding: "UTF-8").delete_prefix(Report::BYTE_ORDER_MARK), headers: true)

      assert_includes err, "held: pat@example.com [Givebutter 50]: Givebutter's phone number changed since the report"
      assert_match(/Held back \(remaining report\)\s+1$/, out)
      assert_includes out, "Remaining report written to #{remaining} (1 contact); review it, then run: " \
                           "giveluv apply #{remaining}"
      assert_equal ["(530) 555-0177"], table["Givebutter phone"]
      assert_equal ["Givebutter's phone number changed since the report; check the new value"], table["Note"]
      assert_not_requested :put, /givebutter/
    end

    def test_apply_dry_run_checks_and_changes_nothing
      stub_contact(50, phones: ["+15305550199"])
      path = write_conflicts([conflict_row(phone: "(530) 555-0100", givebutter_phone: "(530) 555-0199")])

      out, = giveluv("apply", path, "--dry-run")

      assert_includes out, "Apply conflict report (dry run, nothing was changed)"
      assert_match(/Phones added \(old ones kept\)\s+1$/, out)
      assert_not_requested :put, /givebutter/
    end

    def test_apply_exits_nonzero_when_givebutter_rejects_a_change
      stub_contact(50, phones: ["+15305550199"])
      stub_request(:put, "#{CONTACTS}/50").to_return(json_response({ "message" => "Invalid phone." }, status: 422))
      path = write_conflicts([conflict_row(phone: "(530) 555-0100", givebutter_phone: "(530) 555-0199")])

      _, err = giveluv("apply", path, exits: true)

      assert_includes err, "Givebutter rejected the phone: Givebutter responded with HTTP 422: Invalid phone."
      assert_includes err, "1 row was rejected; see the warnings above."
    end

    def test_apply_refuses_a_file_that_is_not_a_conflict_report
      path = File.join(@home, "other.csv")
      CSV.open(path, "w") { |csv| csv << %w[Name Email] << %w[Pat pat@example.com] }

      _, err = giveluv("apply", path, exits: true)

      assert_includes err, "is missing the Givebutter ID, Givebutter name"
      refute_includes err, ".rb:"
    end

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
      stub_apis(people: [])

      giveluv("full")

      assert_requested :get, PEOPLE, query: hash_including({}), headers: { "Authorization" => "Bearer sl-from-file" },
                                     times: 1
      assert_requested :get, CONTACTS, query: hash_including({}), headers: { "Authorization" => "Bearer gb-from-file" }
    end

    def test_a_readable_config_file_draws_a_warning
      write_config("country: US\n", mode: 0o644)
      stub_apis(people: [])

      _, err = giveluv("full")

      assert_includes err, "chmod 600 #{@paths.config_file}"
    end

    def test_a_rejected_api_key_stops_the_sync
      stub_apis(people: [])
      stub_request(:get, CONTACTS).with(query: hash_including({}))
                                  .to_return(json_response({ "message" => "Unauthenticated." }, status: 401))

      _, err = giveluv("full", exits: true)

      assert_includes err, "Givebutter responded with HTTP 401: Unauthenticated."
      assert_match(/Last sync\s+never/, giveluv("status").first)
    end

    def test_a_shelterluv_key_without_the_people_scope_stops_the_sync_before_reading_givebutter
      stub_request(:get, PEOPLE).with(query: hash_including({})).to_return(json_response([], status: 403))

      _, err = giveluv("full", exits: true)

      assert_includes err, "Shelterluv responded with HTTP 403: the API key has no People scope"
      assert_not_requested :get, CONTACTS, query: hash_including({})
    end

    def test_a_rejected_contact_is_reported_and_exits_nonzero_after_finishing
      stub_apis(people: [adopter(1, recent: true), adopter(2, recent: true)])
      stub_request(:post, CONTACTS).with(body: hash_including("primary_email" => "adopter1@example.com"))
                                   .to_return(json_response({ "message" => "The name is required." }, status: 422))

      out, err = giveluv("full", exits: true)

      assert_match(/Failed\s+1$/, out)
      assert_match(/Created\s+1$/, out)
      assert_includes err, "failed: adopter1@example.com [Shelterluv 1]"
      assert_includes err, "The name is required."
      assert_includes err, "1 person failed"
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

    # Imports a five-row Mightycause file into a Givebutter holding two of its
    # donors: one tagged already whose phone differs and who lacks an
    # address, one whose phone agrees. The file repeats a donor, has an
    # anonymous gift, and brings one new donor.
    def import_mightycause
      stub_apis(people: [], contacts: [contact(50, "pat@example.com", phones: ["+15305550199"], tags: ["GT2026"]),
                                       contact(51, "sam@example.com", first_name: "Sam", last_name: "Donor",
                                                                      phones: ["+15305550101"])])
      stub_request(:put, %r{#{CONTACTS}/\d+}).to_return(json_response({}))
      stub_transactions([{ "id" => 1, "internal_note" => "Mightycause #3: earlier run" }])
      path = write_mightycause([["1", "Pat", "Adopter", "12 Main St", "Yreka", "CA", "96097", "pat@example.com",
                                 "(530) 555-0100", "$ 10.00", "12/01/2026", "20:00:37", "Credit Card"],
                                ["2", "Sam", "Donor", "", "", "", "", "SAM@example.com", "530 555 0101", "$ 20.00",
                                 "12/01/2026", "", "Check"],
                                ["3", "Pat", "Adopter", "", "", "", "", "pat@example.com", "(530) 555-0100", "$ 5.00",
                                 "12/01/2026", "", "Credit Card"],
                                ["4", "Anonymous", "Anonymous", "Anonymous", "Yreka", "CA", "96097", "Anonymous",
                                 "Anonymous", "$ 500.00", "12/01/2026", "", "Credit Card"],
                                ["5", "New", "Donor", "1 Elm St", "Weed", "CA", "96094", "new@example.com", "",
                                 "$ 50.00", "12/01/2026", "", "Bank Account"]])
      giveluv("mightycause", path, "--tag", "GT2026", "--campaign", "YBLI3G")
    end

    # Records a Donations Taken report into a Givebutter that knows one of
    # its two donors and holds one of her gifts already. She gave a donation
    # and covered its card fee, a gift recorded before, and two more, the later
    # of them since refunded; the other donor has no email and paid by check.
    def record_donations(*options)
      stub_apis(people: [], contacts: [contact(50, "pat@example.com")])
      stub_request(:put, %r{#{CONTACTS}/\d+}).to_return(json_response({}))
      stub_transactions([{ "id" => 1, "contact_id" => 50,
                           "external_id" => { "label" => "Shelterluv", "external_id" => "SISK-T-12" } }])
      check = { donor: "SISK-P-9", first: "Chris", last: "Check", email: nil, payment: "Check (3141)",
                address: ["3 Pine St", nil, "Weed", "CA", 96_094] }
      path = write_donations([donation("SISK-T-11", 25), donation("SISK-T-11", 1.03, item: "Covered Fee Donation"),
                              donation("SISK-T-12", 25), donation("SISK-T-13", 25), donation("SISK-T-14", 25),
                              donation("SISK-T-15", 100, fund: "General Donation", memo: "In memory of Moxie", **check),
                              donation("SISK-T-16", -25, item: "Refunded: Donation", type: "Refund")])
      giveluv("donations", path, "--campaign", "YBLI3G", *options)
    end

    # One row of Shelterluv's Donations Taken report.
    def donation(id, amount, item: "Donation", type: "Sale", fund: "Monthly Donors", payment: "Shelterpay Credit/Debit",
                 memo: nil, donor: "SISK-P-28", first: "Pat", last: "Adopter", address: Array.new(5),
                 email: "pat@example.com")
      [item, id, type, Time.utc(2026, 11, 30), fund, "Shelter", amount, "sisk.staff", nil, payment, memo, donor, first,
       last, *address, nil, nil, nil, email]
    end

    # Writes a Donations Taken report as Shelterluv exports one.
    def write_donations(rows)
      headers = ["Item Name", "Transaction ID", "Transaction Type", "Transaction Date", "Fund / GL Code", "Department",
                 "Donation Amount", "By (User)", "Cash Drawer", "Payment Type", "Donation Memo", "Person ID",
                 "Person First Name", "Person Last Name", "Person Street Address 1", "Person Street Address 2",
                 "Person City", "Person State", "Person Zip", "Person Home Phone", "Person Cell Phone",
                 "Person Work Phone", "Person Primary Email"]
      TestSupport::Xlsx.write(File.join(@home, "donations-taken.xlsx"), [headers, *rows])
    end

    # Stubs Givebutter's transactions: `existing` are listed, and each one
    # posted is kept in @transactions.
    def stub_transactions(existing = [])
      @transactions = []
      stub_request(:get, TRANSACTIONS).with(query: hash_including({}))
                                      .to_return(json_response({ "data" => existing, "links" => { "next" => nil } }))
      stub_request(:post, TRANSACTIONS).to_return do |request|
        @transactions << JSON.parse(request.body)
        json_response({ "data" => { "id" => 100 + @transactions.size } })
      end
    end

    # Writes a one-row report of a donor whose phone differs from the
    # contact's, and returns the command's output and the parsed CSV.
    def mightycause_report
      stub_apis(people: [], contacts: [contact(50, "pat@example.com", phones: ["+15305550199"])])
      stub_transactions
      file = write_mightycause([["24617235", "Pat", "Adopter", "12 Main St", "Yreka", "CA", "96097",
                                 "pat@example.com", "(530) 555-0100", "$ 10.00", "12/01/2026", "", "Credit Card"]])
      path = File.join(@home, "review.csv")
      out, = giveluv("mightycause", file, "--tag", "GT2026", "--campaign", "YBLI3G", "--report", path,
                     "--conflicts", File.join(@home, "conflicts.csv"))
      [out, CSV.parse(File.read(path, encoding: "UTF-8").delete_prefix(Report::BYTE_ORDER_MARK), headers: true)]
    end

    # Stubs the contact Givebutter answers for `giveluv apply`.
    def stub_contact(id, **fields)
      stub_request(:get, "#{CONTACTS}/#{id}")
        .to_return(json_response({ "data" => contact(id, "pat@example.com", **fields) }))
    end

    def conflict_row(phone: nil, givebutter_phone: nil, street: nil, givebutter_address: nil)
      ["50", "Pat Adopter", "pat@example.com", "Pat", "Adopter", phone, givebutter_phone,
       street, nil, street && "Yreka", street && "CA", street && "96097", givebutter_address, "1", nil]
    end

    def write_conflicts(rows)
      path = File.join(@home, "conflicts.csv")
      CSV.open(path, "w") do |csv|
        csv << Conflicts::HEADERS
        rows.each { |row| csv << row }
      end
      path
    end

    # Writes a Mightycause donations export with the columns giveluv reads.
    def write_mightycause(rows)
      path = File.join(@home, "Donations.csv")
      CSV.open(path, "w") do |csv|
        csv << ["Tracking #", "Donor First Name", "Donor Last Name", "Address", "City", "State", "Zip", "Email",
                "Primary Phone Number (ID9681)", "Amount", "Date", "Time (Pacific)", "Payment Method",
                "Giving Event Name"]
        rows.each { |row| csv << [*row, *Array.new(13 - row.size), "North State Giving Tuesday 2026"] }
      end
      path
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
    # A recent adopter was also added to Shelterluv recently.
    def adopter(number, extra = {}, recent:)
      record = { "Internal-ID" => number.to_s, "Firstname" => "Pat", "Lastname" => "Adopter",
                 "Email" => "adopter#{number}@example.com" }
      { recent: recent, adopter: true, record: record.merge(extra) }
    end

    # Someone in Shelterluv who never adopted, added long ago.
    def person(number, extra = {})
      record = { "Internal-ID" => number.to_s, "Firstname" => "Pat", "Lastname" => "Person",
                 "Email" => "person#{number}@example.com" }
      { recent: false, adopter: false, record: record.merge(extra) }
    end

    def contact(id, email, tags: [], subscribed: true, first_name: "Pat", last_name: "Adopter", phones: [])
      { "id" => id, "type" => "individual", "first_name" => first_name, "last_name" => last_name,
        "primary_email" => email, "emails" => [], "primary_phone" => phones.first, "phones" => phones,
        "addresses" => [], "tags" => tags, "is_email_subscribed" => subscribed }
    end

    # Stubs both APIs. Shelterluv returns every person, only the adopters
    # when asked with `type`, and only the recent ones when asked with `from`.
    # Givebutter lists `contacts` and accepts new ones and tags, recording
    # each request in @created and @tagged.
    # Notes land on contacts after most runs; `@noted` collects them.
    def stub_notes
      stub_request(:post, %r{#{CONTACTS}/\d+/activities}).to_return do |request|
        @noted << [request.uri.path[%r{contacts/(\d+)}, 1].to_i, JSON.parse(request.body)]
        json_response({ "id" => @noted.size })
      end
    end

    def stub_apis(people:, contacts: [])
      @people_queries = []
      @tagged = []
      stub_notes
      stub_request(:get, PEOPLE).with(query: hash_including({})).to_return do |request|
        query = URI.decode_www_form(request.uri.query.to_s).to_h
        @people_queries << query
        matching = people.select do |entry|
          (entry[:adopter] || !query.key?("type")) && (entry[:recent] || !query.key?("from"))
        end
        json_response({ "success" => 1, "people" => matching.map { |entry| entry[:record] }, "has_more" => false })
      end
      @contact_queries = []
      stub_request(:get, CONTACTS).with(query: hash_including({})).to_return do |request|
        @contact_queries << URI.decode_www_form(request.uri.query.to_s).to_h
        json_response({ "data" => contacts, "links" => { "next" => nil } })
      end
      stub_request(:post, CONTACTS).to_return do |request|
        @created << JSON.parse(request.body)
        json_response(contact(9000 + @created.size, @created.last["primary_email"]))
      end
      stub_request(:post, %r{#{CONTACTS}/\d+/tags/add}).to_return do |request|
        @tagged << [request.uri.path[%r{contacts/(\d+)}, 1].to_i, JSON.parse(request.body)["tags"]]
        json_response({})
      end
    end
  end
end
