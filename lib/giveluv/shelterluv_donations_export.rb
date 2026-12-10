# frozen_string_literal: true

require "date"

module Giveluv
  # The donations in Shelterluv's "Donations Taken" reports, as people the
  # sync can load, each carrying one gift. Shelterluv's API has no feed of
  # donations, so a report exported from Shelterluv is the only way to read
  # them. It answers `people` as MightycauseExport does.
  #
  # The report has a row per item sold, and a transaction has one row, or
  # two when the donor also covered the card fee ("Covered Fee Donation").
  # The rows sharing a Transaction ID are therefore one gift, of the
  # donation. The fee covered on top is not part of it: Givebutter leaves
  # a covered fee out of the amount of its own gifts, and at a checkout
  # that also paid for an adoption the fee is mostly the adoption's. The
  # gift's note says what was covered, and `left_out` counts it. The
  # Transaction ID is the gift's id, which is how a later run knows the
  # gift is in Givebutter already. A person who gave more than once appears
  # once per transaction, and their transactions come together, oldest
  # first, whatever the order of the file.
  #
  # A refund is a later transaction of its own, its amounts negative, with
  # nothing to say which donation it undoes; a void is a negative row
  # inside the donation's own transaction. Each negative row is paired with
  # the row it cancels: the same donor's row for the same item and amount,
  # in the same transaction or else in the latest one before it. A donation
  # cancelled whole is marked refunded, so it is never recorded; one
  # cancelled in part is a gift of what is left. A refund that pairs with
  # nothing, as when the report starts after the donation was made, is
  # kept in `unmatched_refunds` for a person to look into.
  #
  # A covered fee with no donation alongside is what Shelterluv records
  # when a customer covers the card fee on an adoption or other payment.
  # It is no gift either, and is left out unless `fees_alone` is true, in
  # which case it is recorded as a gift of the fee. Three more settings
  # leave donations out: those under the funds in `ignore_funds` (a grant
  # entered as a donation, say), those from the Person IDs in
  # `ignore_donors` (a test record), and those whose Transaction IDs are in
  # `ignore_transactions` (a check also entered in Givebutter by hand).
  # Everything left out is counted in `left_out`.
  class ShelterluvDonationsExport
    COLUMNS = Columns.new("Shelterluv Donations Taken report",
                          required: ["Transaction ID", "Transaction Date", "Item Name", "Donation Amount", "Person ID",
                                     "Person First Name", "Person Last Name"],
                          optional: ["Fund / GL Code", "Payment Type", "Donation Memo", "Person Primary Email",
                                     "Person Cell Phone", "Person Home Phone", "Person Work Phone",
                                     "Person Street Address 1", "Person Street Address 2", "Person City",
                                     "Person State", "Person Zip"])

    # How Shelterluv names the item of a row that cancels another.
    REVERSAL = /\A(Refunded|Voided):\s*/i
    VOIDED = "voided"
    REFUNDED = "refunded"

    COVERED_FEE = "Covered Fee Donation"
    NO_FUND = "Fund Not Assigned"

    # Givebutter's payment methods, by a word in Shelterluv's payment type
    # ("Shelterpay Credit/Debit", "Check (3141)", "Cash").
    PAYMENTS = { /credit|debit|card/i => "card", /che(ck|que)/i => "check", /cash/i => "cash" }.freeze

    # The check number Shelterluv writes after the payment type.
    CHECK_NUMBER = /\bche(?:ck|que)\s*\(\s*([^)]+?)\s*\)/i

    # The phone columns, in the order a number is taken from them.
    PHONES = ["Person Cell Phone", "Person Home Phone", "Person Work Phone"].freeze

    # Month, day and year, as a US spreadsheet writes a date, or year, month and day.
    US_DATE = %r{\A(\d{1,2})/(\d{1,2})/(\d{4})\b}
    ISO_DATE = /\A(\d{4})-(\d{1,2})-(\d{1,2})\b/

    # Longer than any memo seen, and short enough for a note field.
    NOTE_LENGTH = 1000

    # One row of a report. `donor` is the Person ID, `position` where the
    # row falls in time: Shelterluv numbers transactions as they are made.
    Line = Data.define(:id, :item, :amount, :date, :fund, :payment, :memo, :donor, :row, :position) do
      def kind = item.sub(REVERSAL, "")
      def covered_fee? = kind.casecmp?(COVERED_FEE)
      def cents = (amount.abs * 100).round
    end

    # The rows sharing a Transaction ID: one donation.
    Transaction = Data.define(:lines) do
      def id = lines.first.id
      def donor = lines.first.donor
      def position = lines.first.position

      # The row that says what the transaction was: the donation, where a
      # covered fee rides along with one.
      def main = lines.find { |line| !line.covered_fee? } || lines.first

      # The rows that make the gift: the donations, or, for a covered fee
      # with no donation alongside, the fee itself.
      def gift_lines = fee_alone? ? lines : lines.reject(&:covered_fee?)

      # The fee covered on top of a donation, which is no part of the gift.
      def fee_lines = fee_alone? ? [] : lines.select(&:covered_fee?)

      def total = gift_lines.sum(&:amount).round(2)
      def fee_alone? = lines.all?(&:covered_fee?)
      def memos = lines.filter_map(&:memo).uniq
    end

    # What was left out of the gifts: `reason` is :transaction, :donor or
    # :fund (a setting says so), :fee_alone (a covered fee with no donation
    # alongside) or :fee_beside (a fee covered on top of a donation).
    LeftOut = Data.define(:reason, :count, :total)

    # A refund or void that cancels no donation in the reports.
    Refund = Data.define(:id, :amount, :at, :name)

    # Reads the rows of reports into Lines.
    module Rows
      module_function

      # The rows of every report, in order, each placed in time. Reports
      # may overlap, since Shelterluv exports five years at most; a
      # transaction in more than one is taken from the first.
      def read(tables)
        seen = Set.new
        lines = tables.flat_map { |table| fresh(lines_in(table), seen) }
        lines.each_with_index.map { |line, index| line.with(position: [line.id[/\d+\z/].to_i, index]) }
      end

      def fresh(lines, seen)
        lines = lines.reject { |line| seen.include?(line.id) }
        seen.merge(lines.map(&:id))
        lines
      end

      def lines_in(table)
        COLUMNS.check!(table)
        table.filter_map { |row| line(row, table.path || "The report") }
      end

      # A row as a Line; nil for a row with no amount to speak of, or with
      # neither a transaction nor a person, as a line of totals is.
      def line(row, source)
        id = text(row["Transaction ID"])
        donor = text(row["Person ID"])
        return nil if id.empty? && donor.empty?
        raise ExportError, "#{source} has a donation without a Transaction ID" if id.empty?

        amount = read!(row, "Donation Amount", source, id) { |value| amount(value) }
        return nil if amount.zero?

        date = read!(row, "Transaction Date", source, id) { |value| date(value) }
        Line.new(id: id, item: text(row["Item Name"]), amount: amount, date: date, donor: donor, row: row,
                 position: nil, **words(row))
      end

      def words(row)
        { fund: presence(row["Fund / GL Code"]), payment: text(row["Payment Type"]),
          memo: presence(row["Donation Memo"]) }
      end

      # The column's value as the block reads it. One it can't read stops
      # the run: a donation must not be dropped unseen.
      def read!(row, column, source, id)
        yield(row[column]) ||
          raise(ExportError, "#{source}: transaction #{id} has an unreadable #{column}: #{row[column].inspect}")
      end

      # "$ 1,000.00" is 1000.0; "-25", "($25.00)" and a negative number are
      # -25.0. Nil when there is no number.
      def amount(value)
        return value.to_f.round(2) if value.is_a?(Numeric)

        number = Float(text(value).delete("^0-9."), exception: false)
        number && (text(value).match?(/\A[-(]|\A\$\s*-/) ? -number : number).round(2)
      end

      # The day of the transaction. Shelterluv gives a date without a time,
      # which a spreadsheet holds as midnight; the gift is dated midnight
      # in US Pacific time, as Mightycause's are.
      def date(value)
        year, month, day = value.is_a?(Time) ? [value.year, value.month, value.day] : date_parts(text(value))
        year && Pacific.time(year, month, day)
      rescue ArgumentError
        nil
      end

      def date_parts(text)
        if (us = text.match(US_DATE)) then [us[3], us[1], us[2]].map(&:to_i)
        elsif (iso = text.match(ISO_DATE)) then [iso[1], iso[2], iso[3]].map(&:to_i)
        end
      end

      def presence(value)
        value = text(value)
        value.empty? ? nil : value
      end

      def text(value) = value.to_s.strip
    end

    # The refunds and voids among the rows, each paired with the row it
    # cancels: the same donor's row for the same item and amount, in the
    # reversal's own transaction, as a void has, or else in the latest one
    # made before it.
    class Reversals
      # The reversals that cancel nothing.
      attr_reader :unmatched

      def initialize(reversals, sales)
        @open = sales.group_by { |sale| key(sale) }
        @cancelled = {}.compare_by_identity
        @unmatched = reversals.sort_by(&:position).reject { |reversal| cancel(reversal) }
      end

      def cancelled?(line) = @cancelled.key?(line)

      # What is left of the rows once the cancelled ones are taken away.
      def kept(lines) = lines.reject { |line| cancelled?(line) }.sum(&:amount).round(2)

      # How the rows were cancelled: voided, or refunded.
      def word(lines)
        lines.any? { |line| @cancelled[line]&.item.to_s.match?(/\Avoided/i) } ? VOIDED : REFUNDED
      end

      private

      def key(line) = [line.donor, line.kind.downcase, line.cents]

      # Marks the row the reversal cancels, and answers it; nil when there
      # is none.
      def cancel(reversal)
        candidates = @open.fetch(key(reversal), []).reject { |sale| cancelled?(sale) }
        earlier = candidates.select { |sale| (sale.position <=> reversal.position).negative? }
        sale = candidates.find { |candidate| candidate.id == reversal.id } || earlier.max_by(&:position)
        sale && (@cancelled[sale] = reversal)
      end
    end

    # The refunds and voids that cancel no donation in the reports.
    attr_reader :unmatched_refunds

    def self.load(*paths, **settings) = new(*paths.map { |path| Table.load(path) }, **settings)

    def initialize(*tables, ignore_funds: [], ignore_donors: [], ignore_transactions: [], fees_alone: false)
      @ignore_funds = names(ignore_funds)
      @ignore_donors = names(ignore_donors)
      @ignore_transactions = names(ignore_transactions)
      @fees_alone = fees_alone
      @left_out = Hash.new { |tally, reason| tally[reason] = [0, 0.0] }
      sales, reversals = Rows.read(tables).partition { |line| line.amount.positive? }
      @reversals = Reversals.new(reversals, sales)
      @unmatched_refunds = unmatched(@reversals.unmatched)
      @people = people_from(sales)
    end

    # Every donation in the reports, a donor's together and oldest first.
    # `since` is accepted so a Sync can call this as it calls Shelterluv;
    # every donation is always answered, since the transaction ID keeps one
    # already recorded from being recorded again.
    def people(since: nil) # rubocop:disable Lint/UnusedMethodArgument
      @people.each
    end

    def size = @people.size

    # What was left out of the gifts, as LeftOut records.
    def left_out
      @left_out.map { |reason, (count, total)| LeftOut.new(reason: reason, count: count, total: total.round(2)) }
    end

    private

    def names(list) = Array(list).map { |name| name.to_s.strip.downcase }.reject(&:empty?)

    # One person per transaction that isn't left out: the transactions
    # oldest first, then gathered by donor.
    def people_from(sales)
      transactions = sales.group_by(&:id).values.map { |lines| Transaction.new(lines: lines) }.sort_by(&:position)
      kept = transactions.reject { |transaction| left_out?(transaction) }
      kept.group_by(&:donor).values.flatten.map { |transaction| donation(transaction) }
    end

    # Whether the transaction is left out; if so it is counted, whole: a
    # fee covered on top of a donation that is left out goes with it.
    def left_out?(transaction)
      reason = ignored(transaction.main) || (:fee_alone if !@fees_alone && transaction.fee_alone?)
      return false if reason.nil?

      leave_out(reason, @reversals.kept(transaction.lines))
      true
    end

    def leave_out(reason, amount)
      @left_out[reason][0] += 1
      @left_out[reason][1] += amount
    end

    # Why the settings ignore a row, or nil: they name its transaction, its
    # donor or its fund.
    def ignored(line)
      return :transaction if @ignore_transactions.include?(line.id.downcase)
      return :donor if @ignore_donors.include?(line.donor.downcase)

      :fund if @ignore_funds.include?(line.fund.to_s.downcase)
    end

    def unmatched(reversals)
      reversals.reject { |line| ignored(line) }.map do |line|
        Refund.new(id: line.id, amount: line.amount.abs, at: line.date, name: person(line.row, line.id).name)
      end
    end

    # -- gifts ----------------------------------------------------------------

    # The donor carrying the transaction's gift. A fee they covered on top
    # is counted as left out of it.
    def donation(transaction)
      main = transaction.main
      fee = @reversals.kept(transaction.fee_lines)
      leave_out(:fee_beside, fee) if fee.positive?
      person(main.row, main.id).with(gift: gift(transaction, main, fee))
    end

    # The gift is what was kept of the donation. A donation cancelled whole
    # keeps its amount and is marked refunded.
    def gift(transaction, main, fee)
      kept = @reversals.kept(transaction.gift_lines)
      stands = kept.positive?
      refunded = stands ? (transaction.total - kept).round(2) : 0.0
      Gift.new(id: main.id, source: Gifts::SHELTERLUV, amount: stands ? kept : transaction.total, at: main.date,
               payment: payment(main.payment), note: note(transaction, main, fee, refunded),
               refund: stands ? nil : @reversals.word(transaction.gift_lines))
    end

    def payment(type)
      PAYMENTS.find { |pattern, _| type.match?(pattern) }&.last || Gifts::OTHER
    end

    # What the report says about the gift, for the transaction's note: the
    # fund, the fee covered on top, the memos, a check's number, a payment
    # type Givebutter has no name for, and a part refunded.
    def note(transaction, main, fee, refunded)
      parts = [(main.fund unless main.fund.to_s.casecmp?(NO_FUND)), fee_words(transaction, fee), *transaction.memos,
               payment_words(main.payment), (format("$%.2f of it refunded", refunded) if refunded.positive?)]
      text = parts.compact.join("; ")
      text.empty? ? nil : text[0, NOTE_LENGTH]
    end

    def fee_words(transaction, fee)
      return COVERED_FEE if transaction.fee_alone?

      format("the donor also covered a card fee of $%.2f", fee) if fee.positive?
    end

    def payment_words(type)
      number = type[CHECK_NUMBER, 1]
      return "check #{number}" if number

      "paid by #{type}" if payment(type) == Gifts::OTHER && !type.empty?
    end

    # -- people ---------------------------------------------------------------

    # The donor on a row. The id is the transaction's, which is what tells
    # one row of a review from another; the gift carries it too.
    def person(row, id)
      Person.from_api(
        "ID" => id, "Firstname" => text(row["Person First Name"]), "Lastname" => text(row["Person Last Name"]),
        "Email" => text(row["Person Primary Email"]), "Phone" => phone(row),
        "Street" => text(row["Person Street Address 1"]), "Apartment" => text(row["Person Street Address 2"]),
        "City" => text(row["Person City"]), "State" => text(row["Person State"]), "Zip" => zip(row["Person Zip"])
      )
    end

    # The first number that can be used, cell before home before work; or,
    # when none can, the first there is, so the review can show it.
    def phone(row)
      numbers = PHONES.map { |column| text(row[column]) }.reject(&:empty?)
      numbers.find { |number| Phone.normalize(number) } || numbers.first
    end

    # A spreadsheet turns a ZIP code into a number and drops a leading zero.
    def zip(value)
      code = text(value)
      code.match?(/\A\d{3,4}\z/) ? code.rjust(5, "0") : code
    end

    def text(value) = value.to_s.strip
  end
end
