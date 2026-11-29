# frozen_string_literal: true

require "json"

module Proof
  module Sqlite
    module Columns
      module Systems
        def self.columns(member, value)
          systems = value #: Set[OS]
          { member => JSON.generate(systems.map(&:to_s).sort!) }
        end

        def self.value(member, row)
          JSON.parse(String(row[member])).map { |name| OS.new(name:) }
        end
      end
    end
  end
end
