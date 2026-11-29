# frozen_string_literal: true

module Proof
  module Sqlite
    module Columns
      module Word
        def self.columns(member, value)
          reason = value #: Symbol
          { member => reason.name }
        end

        def self.value(member, row)
          String(row[member]).to_sym
        end
      end
    end
  end
end
