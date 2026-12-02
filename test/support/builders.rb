# frozen_string_literal: true

require "json"
require "tmpdir"

module Giveluv
  module TestSupport
    # Shorthand for building the records the tests pass around.
    module Builders
      def build_person(id: "1", email: "pat@example.com", first_name: "Pat", last_name: "Adopter", **details)
        Shelterluv::Person.new(id: id, first_name: first_name, last_name: last_name, email: email, **details)
      end

      def build_address(street: "12 Main St", unit: nil, city: "Yreka", state: "CA", zip: "96097")
        Shelterluv::Address.new(street: street, unit: unit, city: city, state: state, zip: zip)
      end

      def build_contact(id: "100", emails: ["pat@example.com"], tags: [], subscribed: true,
                        first_name: "Pat", last_name: "Adopter", **details)
        Givebutter::Contact.new(id: id, first_name: first_name, last_name: last_name,
                                emails: emails, tags: tags, subscribed: subscribed, **details)
      end

      def build_givebutter_address(line1: "12 Main St", line2: nil, city: "Yreka", state: "CA", zip: "96097",
                                   country: "USA", primary: true, id: nil)
        Givebutter::Address.new(id: id, line1: line1, line2: line2, city: city, state: state, zip: zip,
                                country: country, primary: primary)
      end

      def json_response(body, status: 200, headers: {})
        { status: status, body: JSON.generate(body), headers: { "Content-Type" => "application/json" }.merge(headers) }
      end

      # Runs the block with the given environment variables set, restoring
      # the previous values afterwards. A nil value unsets the variable.
      def with_env(variables)
        previous = variables.to_h { |name, _| [name, ENV.fetch(name, nil)] }
        variables.each { |name, value| ENV[name] = value }
        yield
      ensure
        previous.each { |name, value| ENV[name] = value }
      end
    end
  end
end
