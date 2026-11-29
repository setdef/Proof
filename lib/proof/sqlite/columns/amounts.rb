# frozen_string_literal: true

module Proof
  module Sqlite
    module Columns
      module Amounts
        def self.columns(_member, value)
          resources = value #: Resources
          resources.to_h
        end

        def self.value(_member, row)
          Resources.new(cpus: Integer(row[:cpus]), megabytes: Integer(row[:megabytes]))
        end
      end
    end
  end
end
