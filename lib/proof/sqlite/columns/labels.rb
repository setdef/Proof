# frozen_string_literal: true

require "json"

module Proof
  module Sqlite
    module Columns
      module Labels
        def self.columns(member, value)
          labels = value #: LabelSet
          { member => JSON.generate(labels.labels.map(&:name).sort!) }
        end

        def self.value(member, row)
          LabelSet.of(*JSON.parse(String(row[member])))
        end
      end
    end
  end
end
