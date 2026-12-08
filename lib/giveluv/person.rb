# frozen_string_literal: true

module Giveluv
  # A postal address from a Shelterluv person record. Built when there is a
  # street and at least one of city, state and ZIP, so whatever Shelterluv
  # holds can go to Givebutter; `complete?` says whether all four are there,
  # which Givebutter's file importer insists on.
  Address = Data.define(:street, :unit, :city, :state, :zip) do
    def self.from_api(attributes)
      street, unit, city, state, zip = %w[Street Apartment City State Zip].map { |key| presence(attributes[key]) }
      return nil if street.nil? || [city, state, zip].all?(&:nil?)

      new(street: street, unit: unit, city: city, state: state, zip: zip)
    end

    def self.presence(value)
      text = value.to_s.strip
      text.empty? ? nil : text
    end

    def complete? = !(city.nil? || state.nil? || zip.nil?)
  end

  # Looks a field up by name while ignoring the case, spaces and punctuation
  # of the key, since Shelterluv's feed and its exports spell the same field
  # differently ("Dangerous Flag", "DangerousFlag").
  module Fields
    module_function

    def fetch(record, *names)
      wanted = names.map { |name| squash(name) }
      record.find { |key, _| wanted.include?(squash(key)) }&.last
    end

    def squash(name)
      name.to_s.downcase.delete("^a-z0-9")
    end
  end

  # Shelterluv's dedicated flags on a person, read as attributes so they
  # become Givebutter tags like any other.
  module Flags
    DANGEROUS = "Dangerous"
    SET = [true, 1, "1", "true", "yes", "y"].freeze

    module_function

    # The attribute names implied by the record's flags.
    def attributes(record)
      set?(Fields.fetch(record, "Dangerous", "IsDangerous", "DangerousFlag")) ? [DANGEROUS] : []
    end

    def set?(value)
      SET.include?(value.is_a?(String) ? value.strip.downcase : value)
    end
  end

  # People's names as the front desk typed them. A name in capitals
  # throughout ("CASEY CADDELL") is written in title case instead, since it
  # is going into a system that writes to the person.
  module Name
    module_function

    def tidy(value)
      text = value.to_s.strip
      return text unless text.match?(/[[:alpha:]]/) && !text.match?(/[[:lower:]]/)

      text.downcase.gsub(/\b[[:lower:]]/, &:upcase)
    end

    # The letters and digits of a name, lowercased, for telling whether two
    # spellings are one name: "Mary-Ann Smith" and "mary ann smith" are.
    def squash(value)
      value.to_s.downcase.gsub(/[^[:alnum:]]/, "")
    end
  end

  # A person record from Shelterluv, reduced to what the sync needs.
  #
  # `emails` holds every usable address, primary first; `email` is the
  # first of them. `phone` is normalized, and nil when Shelterluv holds
  # nothing usable. `raw_email` and `raw_phone` are what Shelterluv
  # actually has, for showing to a human. `attributes` are the names of
  # the person's Shelterluv attributes, which become Givebutter tags.
  # `gift` is the donation a row of a donor file records, a Giveluv::Gift;
  # Shelterluv people have none. `anonymous` marks a gift whose donor chose
  # not to be named; such a row is never loaded.
  Person = Data.define(:id, :first_name, :last_name, :emails, :raw_email, :phone, :raw_phone, :address,
                       :attributes, :gift, :anonymous) do
    # Shelterluv's "Internal-ID" is the stable key. "ID" is the number shown
    # on the person's profile, used here only if the internal one is absent.
    def self.from_api(attributes)
      new(
        id: (attributes["Internal-ID"] || attributes["ID"]).to_s,
        first_name: Name.tidy(attributes["Firstname"]),
        last_name: Name.tidy(attributes["Lastname"]),
        address: Address.from_api(attributes),
        attributes: attributes_from(attributes["Attributes"]) | Flags.attributes(attributes),
        **contact_details(attributes)
      )
    end

    # The emails and phone, normalized and as Shelterluv has them. The
    # secondary email joins the primary when it is usable.
    def self.contact_details(attributes)
      primary = attributes["Email"]
      secondary = Fields.fetch(attributes, "SecondaryEmail", "Email2")
      { emails: [primary, secondary].filter_map { |email| Email.normalize(email) }.uniq,
        raw_email: presence(primary), phone: Phone.normalize(attributes["Phone"]),
        raw_phone: presence(attributes["Phone"]) }
    end

    def self.presence(value)
      text = value.to_s.strip
      text.empty? ? nil : text
    end

    # Attributes arrive as objects with an "AttributeName", as Shelterluv's
    # animal feed sends them, or as plain names, listed or comma-separated.
    def self.attributes_from(value)
      list = value.is_a?(String) ? value.split(/[,;]/) : Array(value)
      list.map { |item| (item.is_a?(Hash) ? item["AttributeName"] || item["Name"] : item).to_s.strip }
          .reject(&:empty?).uniq
    end

    # By hand, a single `email` is enough; `emails` lists more than one.
    def initialize(id:, first_name:, last_name:, email: nil, emails: nil, raw_email: nil, phone: nil,
                   raw_phone: phone, address: nil, attributes: [], gift: nil, anonymous: false)
      emails ||= [email].compact
      super(id: id, first_name: first_name, last_name: last_name, emails: emails,
            raw_email: raw_email || emails.first, phone: phone, raw_phone: raw_phone, address: address,
            attributes: attributes, gift: gift, anonymous: anonymous)
    end

    def email = emails.first
    def anonymous? = anonymous

    # What tells this person from the others in a run: the email, or, for
    # someone without one, the name.
    def key = email || "name:#{Name.squash(name)}"
    def secondary_emails = emails.drop(1)

    def name
      [first_name, last_name].reject(&:empty?).join(" ")
    end

    def named? = !(first_name.strip.empty? && last_name.strip.empty?)
  end
end
