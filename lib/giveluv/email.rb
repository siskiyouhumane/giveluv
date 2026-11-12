# frozen_string_literal: true

module Giveluv
  # Email addresses are the join key between Shelterluv and Givebutter, so
  # both sides are normalized the same way before they are compared.
  module Email
    # Deliberately loose: one @, no whitespace, a dot in the domain.
    PATTERN = /\A[^@\s]+@[^@\s.]+(\.[^@\s.]+)+\z/

    module_function

    # Returns the trimmed, lowercased address, or nil if it is blank or
    # doesn't look like an email address.
    def normalize(value)
      email = value.to_s.strip.downcase
      email.match?(PATTERN) ? email : nil
    end
  end
end
