# frozen_string_literal: true

require "json"

module Proof
  module Sqlite
    module FactRows
      KINDS = Run.constants.to_h { |name| [name.name, Run.const_get(name)] }
        .select { |_name, kind| kind.is_a?(Class) && kind < Run::Fact }
        .freeze
      MEMBER_COLUMNS = %i[position os labels cpus megabytes host runner exit_status signal bytes reason].freeze
      UNKNOWN_KIND = "a stored fact is of no kind that a run has, not %p"
      public_constant(:KINDS, :MEMBER_COLUMNS)
      private_constant(:UNKNOWN_KIND)

      def self.row(id, version, fact)
        # A row has every column that a member can fill, because a multi-row insert takes its columns from the first row
        # and drops the rest.
        {
          **MEMBER_COLUMNS.to_h { |column| [column, nil] },
          run_id: id.to_s,
          version:,
          kind: kind(fact),
          **columns(fact),
        }
      end

      def self.fact(row)
        kind = kind_of(row)
        kind.new(**kind.members.to_h { |member| [member, Columns.of(member).value(member, row)] })
      rescue JSON::ParserError, TypeError => e
        raise(InvalidFactError, "a stored fact can't be read: #{e.message}")
      end

      def self.kind(fact)
        fact.class.name.to_s.split("::").last.to_s
      end

      def self.kind_of(row)
        name = String(row[:kind])
        KINDS[name] || raise(InvalidFactError, format(UNKNOWN_KIND, name))
      end

      def self.columns(fact)
        fact.to_h
          .flat_map { |member, value| Columns.of(member).columns(member, value).to_a }
          .to_h
      end
      private_class_method(:kind_of, :columns)
    end
  end
end
