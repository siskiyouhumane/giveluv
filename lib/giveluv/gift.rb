# frozen_string_literal: true

module Giveluv
  # How gifts are written down for Givebutter: the payment methods it knows
  # and the marks on a transaction that say giveluv recorded it, where the
  # gift came from and which gift it was.
  module Gifts
    # Where gifts come from. A source's name is the label on the external
    # id of the transactions recorded for it, and opens their internal note.
    MIGHTYCAUSE = "Mightycause"
    SHELTERLUV = "Shelterluv"
    SOURCES = [MIGHTYCAUSE, SHELTERLUV].freeze

    # What each source calls a gift's id, for the log and the notes left on
    # contacts.
    ID_WORDS = { MIGHTYCAUSE => "tracking #", SHELTERLUV => "Shelterluv transaction" }.freeze

    # How a gift's source and id are written into the transaction's
    # internal note, and found in one.
    NOTE = "%s #%s"
    NOTE_PATTERN = /\b(#{SOURCES.join('|')}) #([\w-]+)/i

    # Givebutter's payment methods, as a donor file names them. Anything
    # else is "other".
    PAYMENTS = {
      "credit card" => "card", "debit card" => "card", "card" => "card", "bank account" => "ach", "ach" => "ach",
      "cash" => "cash", "check" => "check", "cheque" => "check", "paypal" => "paypal", "venmo" => "venmo"
    }.freeze
    OTHER = "other"

    module_function

    def payment_for(name)
      PAYMENTS.fetch(name.to_s.strip.downcase, OTHER)
    end

    # What tells one gift from every other: its source and its id there. A
    # Shelterluv transaction and a Mightycause donation can share a number
    # and still be two gifts.
    def key(source, id)
      [SOURCES.find { |name| name.casecmp?(source.to_s.strip) }, id.to_s.strip]
    end

    # The keys of the gifts an internal note names.
    def keys_in(note)
      note.to_s.scan(NOTE_PATTERN).map { |source, id| key(source, id) }
    end

    # The keys of the gifts a Givebutter transaction stands for: the one in
    # its external id when that is labelled as one of our sources, which is
    # where the id goes now, or else those in its internal note, which is
    # where it went before and still goes for the people reading it. An
    # external id without a label could be any source's, so it counts for
    # each: better to leave a gift unrecorded than to record it twice.
    def keys_of(transaction)
      label, id = external_id(transaction["external_id"])
      return keys_in(transaction["internal_note"]) if id.empty?
      return SOURCES.map { |source| key(source, id) } if label.empty?

      source = key(label, id)
      source.first ? [source] : keys_in(transaction["internal_note"])
    end

    # The label and id of an external id, which Givebutter sends as an
    # object, each "" when absent.
    def external_id(external)
      label, id = external.is_a?(Hash) ? external.values_at("label", "external_id") : [nil, external]
      [label.to_s.strip, id.to_s.strip]
    end
  end

  # One donation read from a donor file, to be recorded in Givebutter as an
  # offline transaction on the donor's contact. `source` is where it came
  # from, one of Gifts::SOURCES, and `id` the source's own number for the
  # gift; together they go on the transaction so the gift is never recorded
  # twice. `at` is when it was made; `payment` is one of Givebutter's
  # payment methods; `refund` is whatever the file says about a refund, nil
  # when none.
  Gift = Data.define(:id, :amount, :at, :payment, :note, :refund, :source) do
    def initialize(id:, amount:, at:, payment: Gifts::OTHER, note: nil, refund: nil, source: Gifts::MIGHTYCAUSE)
      super
    end

    def refunded? = !refund.nil?
    def key = Gifts.key(source, id)

    # The internal note Givebutter gets: the source and id first, then the
    # file's words.
    def internal_note
      [format(Gifts::NOTE, source, id), *note].join(": ")
    end

    def amount_text = format("$%.2f", amount)
  end

  # US Pacific time, which is what Mightycause stamps on its exports. Rather
  # than carry a timezone database, this knows the one rule: daylight time
  # from the second Sunday of March to the first Sunday of November.
  module Pacific
    STANDARD = "-08:00"
    DAYLIGHT = "-07:00"

    module_function

    # A local time from its parts; `clock` is the hour, minute and second,
    # midnight when left out.
    def time(year, month, day, *clock)
      hour, minute, second = clock.fill(0, clock.size, 3 - clock.size)
      Time.new(year, month, day, hour, minute, second, offset(year, month, day, hour))
    end

    def offset(year, month, day, hour)
      date = Time.utc(year, month, day, hour)
      starts = Time.utc(year, 3, nth_sunday(year, 3, 2), 2)
      ends = Time.utc(year, 11, nth_sunday(year, 11, 1), 2)
      date >= starts && date < ends ? DAYLIGHT : STANDARD
    end

    def nth_sunday(year, month, nth)
      first = Time.utc(year, month, 1)
      1 + ((7 - first.wday) % 7) + ((nth - 1) * 7)
    end
  end
end
