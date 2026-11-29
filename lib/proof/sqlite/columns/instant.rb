# frozen_string_literal: true

module Proof
  module Sqlite
    module Columns
      module Instant
        def self.columns(_member, value)
          time = value #: Time
          { at_seconds: time.tv_sec, at_nanoseconds: time.nsec }
        end

        def self.value(_member, row)
          Time.at(Integer(row[:at_seconds]), Integer(row[:at_nanoseconds]), :nsec)
        end
      end
    end
  end
end
