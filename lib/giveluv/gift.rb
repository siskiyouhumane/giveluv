# frozen_string_literal: true

module Giveluv
  # How gifts are written down for Givebutter: the payment methods it knows
  # and the marks on a transaction that say giveluv recorded it and which
  # gift it was.
  module Gifts
    # The label on the transaction's external id, which holds the gift's id.
    LABEL = "Mightycause"

    # How a gift's id is written into the transaction's internal note.
    NOTE = "Mightycause #%s"
    NOTE_PATTERN = /Mightycause #(\d+)/

    # Givebutter's payment methods, as a donor file names them. Anything
    # else is "other".
    PAYMENTS = {
      "credit card" => "card", "card" => "card", "bank account" => "ach", "ach" => "ach",
      "cash" => "cash", "check" => "check", "cheque" => "check", "paypal" => "paypal", "venmo" => "venmo"
    }.freeze
    OTHER = "other"

    module_function

    def payment_for(name)
      PAYMENTS.fetch(name.to_s.strip.downcase, OTHER)
    end

    # The gift id in a transaction's internal note, or nil.
    def id_in(note)
      note.to_s[NOTE_PATTERN, 1]
    end

    # The gift id a Givebutter transaction carries, or nil: in its external
    # id under our label, which is where it goes now, or else in its
    # internal note, which is where it went before and still goes for the
    # people reading it.
    def id_of(transaction)
      external = transaction["external_id"]
      id = external.is_a?(Hash) ? labelled_id(external) : external
      id = id.to_s.strip
      id.empty? ? id_in(transaction["internal_note"]) : id
    end

    # The id in an external id object, unless it is labelled as another
    # system's.
    def labelled_id(external)
      label = external["label"].to_s.strip
      external["external_id"] if label.empty? || label.casecmp?(LABEL)
    end
  end

  # One donation read from a donor file, to be recorded in Givebutter as an
  # offline transaction on the donor's contact. `id` is the file's own
  # number for the gift, which goes into the transaction's internal note so
  # the gift is never recorded twice; `at` is when it was made; `payment` is
  # one of Givebutter's payment methods; `refund` is whatever the file says
  # about a refund, nil when none.
  Gift = Data.define(:id, :amount, :at, :payment, :note, :refund) do
    def initialize(id:, amount:, at:, payment: Gifts::OTHER, note: nil, refund: nil)
      super
    end

    def refunded? = !refund.nil?

    # The internal note Givebutter gets: the id first, then the file's words.
    def internal_note
      [format(Gifts::NOTE, id), *note].join(": ")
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
