# frozen_string_literal: true

require_relative("columns/amounts")
require_relative("columns/instant")
require_relative("columns/labels")
require_relative("columns/plain")
require_relative("columns/systems")
require_relative("columns/word")

module Proof
  module Sqlite
    module Columns
      # @type var table: Hash[Symbol, _Form]
      table = { at: Instant, os: Systems, labels: Labels, resources: Amounts, reason: Word }
      TABLE = table.freeze
      private_constant(:Instant, :Systems, :Labels, :Amounts, :Word, :Plain, :TABLE)

      def self.of(member)
        TABLE.fetch(member, Plain)
      end
    end
  end
end
