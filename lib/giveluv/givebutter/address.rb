# frozen_string_literal: true

module Giveluv
  module Givebutter
    # The spellings of an address that people and systems swap freely, each
    # written one way, so "12 Main Street, Mount Shasta" and "12 MAIN ST, Mt.
    # Shasta" compare equal. "P.O." and "PO" both vanish before "Box", and so
    # does the word for a highway: "2325 US-97" is "2325 Highway 97".
    ABBREVIATIONS = {
      "street" => "st", "avenue" => "ave", "av" => "ave", "road" => "rd", "drive" => "dr", "lane" => "ln",
      "court" => "ct", "boulevard" => "blvd", "place" => "pl", "trail" => "trl",
      "circle" => "cir", "terrace" => "ter", "parkway" => "pkwy", "way" => "wy", "north" => "n", "south" => "s",
      "east" => "e", "west" => "w", "mount" => "mt", "apartment" => "apt", "suite" => "ste", "number" => "no",
      "highway" => "", "hwy" => "", "us" => "", "route" => "", "rte" => "", "p" => "", "o" => "", "po" => ""
    }.freeze

    # A postal address already on a Givebutter contact, as Givebutter sent it.
    Address = Data.define(:id, :line1, :line2, :city, :state, :zip, :country, :primary) do
      def self.from_api(attributes)
        new(
          id: presence(attributes["id"]),
          line1: presence(attributes["address_1"]), line2: presence(attributes["address_2"]),
          city: presence(attributes["city"]), state: presence(attributes["state"]),
          zip: presence(attributes["zipcode"]), country: presence(attributes["country"]),
          primary: [true, 1, "1", "true"].include?(attributes["is_primary"])
        )
      end

      def self.presence(value)
        text = value.to_s.strip
        text.empty? ? nil : text
      end

      def initialize(line1:, line2:, city:, state:, zip:, country:, primary:, id: nil)
        super
      end

      # Whether this is the same place as a Shelterluv-style address: same
      # street and unit, city, state and five-digit ZIP, ignoring case,
      # spacing, punctuation and the usual abbreviations, so "12 Main
      # Street, Mount Shasta" is "12 MAIN ST, Mt. Shasta". A different
      # house number, street or town is a different place.
      def same_place?(address)
        [[line1, line2], [city], [state], [zip.to_s[0, 5]]].zip(
          [[address.street, address.unit], [address.city], [address.state], [address.zip.to_s[0, 5]]]
        ).all? { |ours, theirs| Address.squash(ours) == Address.squash(theirs) }
      end

      # Whether this is nearly the same place as a Shelterluv-style address:
      # not the same, but off by the kind of slip a typo or a dropped word
      # makes, so the two are probably one address written twice. The state
      # must agree. The ZIP, the city and the street may each be missing on
      # one side or differ by up to two letters ("McArthur" and "McArthhur",
      # "Place Rd" and "Placed Rd"), or one may just be the start of the
      # other ("305 Terry Lynn" and "305 Terry Lynn Avenue", an address with
      # and without its unit). A house or box number may differ by one digit
      # (3050 and 3051), never in length: 12 and 1200 are different houses.
      def near?(address)
        return false if same_place?(address)

        ours = parts
        theirs = Address.parts_of(address)
        ours[:state] == theirs[:state] && close?(ours[:zip], theirs[:zip]) && close?(ours[:city], theirs[:city]) &&
          near_street?(ours, theirs)
      end

      # The parts the near comparison looks at: state and city squashed, the
      # five-digit ZIP, and the street with its unit both as abbreviated
      # words and as one string of the letters and digits typed.
      def self.parts(state, zip, city, street)
        { state: squash([state]), zip: zip.to_s[0, 5], city: squash([city]), street: words(street),
          typed: street.join.downcase.gsub(/[^a-z0-9]/, "") }
      end

      def self.parts_of(address) = parts(address.state, address.zip, address.city, [address.street, address.unit])

      def self.squash(parts) = words(parts).join

      def self.words(parts)
        parts.join(" ").downcase.gsub(/[^a-z0-9]+/, " ").split.map { |word| ABBREVIATIONS.fetch(word, word) }
             .reject(&:empty?)
      end

      # The number of single-letter edits that turn one string into another.
      def self.distance(from, into)
        row = (0..into.length).to_a
        from.each_char.with_index(1) { |char, index| row = edits(row, char, index, into) }
        row.last
      end

      def self.edits(row, char, index, into)
        edits = [index]
        into.each_char.with_index(1) do |other, column|
          edits << [row[column] + 1, edits[column - 1] + 1, row[column - 1] + (char == other ? 0 : 1)].min
        end
        edits
      end

      private

      def parts = Address.parts(state, zip, city, [line1, line2])

      def close?(ours, theirs)
        return true if ours.empty? || theirs.empty? || ours == theirs
        return true if ours.start_with?(theirs) || theirs.start_with?(ours)

        Address.distance(ours, theirs) <= 2
      end

      # The house numbers must be the same house; the rest of the street is
      # compared abbreviated and, since a typo can defeat an abbreviation
      # ("Placed" is not "Place"), as typed.
      def near_street?(ours, theirs)
        our_number, our_rest = split_number(ours[:street])
        their_number, their_rest = split_number(theirs[:street])
        return false unless same_house?(our_number, their_number)

        close?(our_rest, their_rest) || close?(ours[:typed], theirs[:typed])
      end

      # The house number, or the box number after "Box", stripped of a
      # trailing letter ("1224A" is house 1224), and the rest of the street.
      def split_number(words)
        words = words.dup
        index = words.first == "box" ? 1 : 0
        number = words[index].to_s.match?(/\A\d/) ? words.delete_at(index) : ""
        [number.sub(/[a-z]+\z/, ""), words.join]
      end

      def same_house?(ours, theirs)
        return ours == theirs if ours.length != theirs.length

        Address.distance(ours, theirs) <= 1
      end
    end
  end
end
