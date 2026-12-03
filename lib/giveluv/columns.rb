# frozen_string_literal: true

module Giveluv
  # The columns an exported file must have before giveluv reads it, and the
  # message that tells the person exporting it exactly what to include.
  #
  # `required` columns must all be present. `either` lists alternatives, each
  # a group of columns, of which one whole group must be present ("Name", or
  # both "First Name" and "Last Name"). `optional` columns are read when
  # present and named in the message so the export can carry them.
  class Columns
    attr_reader :kind, :required, :either, :optional

    def initialize(kind, required:, either: [], optional: [])
      @kind = kind
      @required = required
      @either = either
      @optional = optional
    end

    # Raises an ExportError naming the missing columns and everything the
    # file should hold, unless the table has what it needs.
    def check!(table)
      missing = required.reject { |name| table.column?(name) }
      return table if missing.empty? && alternative?(table)

      raise ExportError, message(table.path || "The file", missing)
    end

    # Whether one of the alternative groups is wholly present.
    def alternative?(table)
      either.empty? || either.any? { |group| group.all? { |name| table.column?(name) } }
    end

    private

    def message(path, missing)
      [missing_sentence(path, missing), "A #{kind} must include these columns: #{needed}.",
       (optional.empty? ? nil : "These columns are read when present: #{optional.join(', ')}."),
       "Export the file again with the missing columns included."].compact.join("\n")
    end

    def missing_sentence(path, missing)
      return "#{path} is missing the #{list(missing)} column#{'s' if missing.size > 1}." unless missing.empty?

      "#{path} has none of these: #{either.map { |group| list(group) }.join('; ')}."
    end

    # Everything required, then the alternatives: "either A, or both B and C".
    def needed
      choices = either.map { |group| group.size > 1 ? "both #{list(group)}" : group.first }
      [*required, (choices.empty? ? nil : "and either #{choices.join(', or ')}")].compact.join(", ")
    end

    def list(names)
      return names.first.to_s if names.size == 1

      "#{names[0..-2].join(', ')} and #{names.last}"
    end
  end
end
