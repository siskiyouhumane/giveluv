# frozen_string_literal: true

require "set"

module Giveluv
  # The hand-edited list of email addresses giveluv must leave alone.
  #
  # One address per line. Blank lines are ignored, and so is anything after a
  # `#`, so each entry can carry a note about why it is there.
  class Exclusions
    TEMPLATE = <<~TEXT
      # Email addresses giveluv should ignore, one per line.
      #
      # A listed address is skipped completely: giveluv won't create it in
      # Givebutter and won't touch a contact that already exists there.
      # Matching ignores case. Anything after a # is a comment.
      #
      # someone@example.com   # asked not to be contacted, 2026-03
    TEXT

    include Enumerable

    def self.load(path)
      File.exist?(path) ? parse(File.read(path)) : new
    end

    def self.parse(text)
      new(text.each_line.map { |line| line.sub(/#.*/, "") })
    end

    def initialize(emails = [])
      @emails = emails.filter_map { |email| Email.normalize(email) }.to_set
    end

    def include?(email)
      normalized = Email.normalize(email)
      !normalized.nil? && @emails.include?(normalized)
    end

    def each(&) = @emails.each(&)
    def size = @emails.size
    def empty? = @emails.empty?
  end
end
