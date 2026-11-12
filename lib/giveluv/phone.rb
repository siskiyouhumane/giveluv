# frozen_string_literal: true

module Giveluv
  # Phone numbers arrive from Shelterluv however the front desk typed them.
  # They are normalized to E.164 ("+15305550100") before going to Givebutter.
  module Phone
    # A trailing extension: "x12", "ext. 12", "extension 12", "#12".
    EXTENSION = /\s*(?:extension|ext\.?|x|#)\s*\d+\s*\z/i

    # North American numbers: an optional leading 1, then ten digits whose
    # area code and exchange both start with 2-9.
    NORTH_AMERICAN = /\A1?([2-9]\d{2}[2-9]\d{6})\z/

    # Any other country: written with a leading +, 8 to 15 digits, no leading 0.
    INTERNATIONAL = /\A[1-9]\d{7,14}\z/

    module_function

    # Returns the number in E.164 form, or nil if it can't be read as one
    # complete phone number. A number without a country code is taken to be
    # North American. Extensions are dropped, since E.164 has no place for them.
    def normalize(value)
      text = value.to_s.strip.sub(EXTENSION, "")
      digits = text.delete("^0-9")

      if (match = digits.match(NORTH_AMERICAN))
        "+1#{match[1]}"
      elsif text.start_with?("+") && !digits.start_with?("1") && digits.match?(INTERNATIONAL)
        "+#{digits}"
      end
    end

    # A normalized number written the way people read them:
    # "+15305550100" becomes "(530) 555-0100". Other countries are left as is.
    def display(number)
      match = number.to_s.match(/\A\+1(\d{3})(\d{3})(\d{4})\z/)
      match ? "(#{match[1]}) #{match[2]}-#{match[3]}" : number
    end
  end
end
