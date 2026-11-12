# frozen_string_literal: true

module Giveluv
  module Shelterluv
    # A postal address from a Shelterluv person record. Only built when the
    # street, city, state and ZIP are all present; a partial address is nil.
    Address = Data.define(:street, :unit, :city, :state, :zip) do
      def self.from_api(attributes)
        street, unit, city, state, zip = %w[Street Apartment City State Zip].map { |key| attributes[key].to_s.strip }
        return nil if [street, city, state, zip].any?(&:empty?)

        new(street: street, unit: unit.empty? ? nil : unit, city: city, state: state, zip: zip)
      end
    end

    # A person record from Shelterluv, reduced to what the sync needs.
    #
    # `email` and `phone` are normalized, and nil when Shelterluv holds
    # nothing usable. `raw_email` and `raw_phone` are what Shelterluv
    # actually has, for showing to a human.
    Person = Data.define(:id, :first_name, :last_name, :email, :raw_email, :phone, :raw_phone, :address) do
      # Shelterluv's "Internal-ID" is the stable key. "ID" is the number shown
      # on the person's profile, used here only if the internal one is absent.
      def self.from_api(attributes)
        new(
          id: (attributes["Internal-ID"] || attributes["ID"]).to_s,
          first_name: attributes["Firstname"].to_s.strip,
          last_name: attributes["Lastname"].to_s.strip,
          email: Email.normalize(attributes["Email"]),
          raw_email: presence(attributes["Email"]),
          phone: Phone.normalize(attributes["Phone"]),
          raw_phone: presence(attributes["Phone"]),
          address: Address.from_api(attributes)
        )
      end

      def self.presence(value)
        text = value.to_s.strip
        text.empty? ? nil : text
      end

      def initialize(id:, first_name:, last_name:, email:, raw_email: email, phone: nil, raw_phone: phone,
                     address: nil)
        super
      end

      def name
        [first_name, last_name].reject(&:empty?).join(" ")
      end
    end
  end
end
