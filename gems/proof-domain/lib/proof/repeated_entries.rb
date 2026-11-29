# frozen_string_literal: true

require_relative("name")

module Proof
  module RepeatedEntries
    MESSAGE = "two %<plural>s are named %<name>p. Each %<singular>s has one entry, so merge them into one"
    private_constant(:MESSAGE)

    def self.refuse(entries, plural, singular)
      name = Name.repeated(entries.map(&:name))
      return unless name

      raise(InvalidPoolFileError, format(MESSAGE, plural:, name:, singular:))
    end
  end
  private_constant(:RepeatedEntries)
end
