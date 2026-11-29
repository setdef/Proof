# frozen_string_literal: true

require_relative("name")

module Proof
  module SharedRunners
    MESSAGE = "the runner %<runner>p is listed on the hosts %<first>p and %<second>p. " \
      "A runner is one operating system on one host, so list it on one"
    private_constant(:MESSAGE)

    def self.refuse(hosts)
      runner = Name.repeated(hosts.flat_map(&:runners))
      return unless runner

      first, second = hosts.filter_map { |host| host.name if lists?(host, runner) }
      raise(InvalidPoolFileError, format(MESSAGE, runner:, first:, second:))
    end

    def self.lists?(host, runner)
      host.runners.any? { |other| Name.same?(other, runner) }
    end
    private_class_method(:lists?)
  end
  private_constant(:SharedRunners)
end
