# frozen_string_literal: true

module Proof
  module Sqlite
    module Columns
      module Plain
        def self.columns(member, value)
          stored = value #: String | Integer | nil
          { member => stored }
        end

        def self.value(member, row)
          row[member]
        end
      end
    end
  end
end
