# frozen_string_literal: true

# SimpleCov starts before anything from lib loads, so it sees every line.
require "simplecov"
require_relative("support/coverage_profile")

SimpleCov.start(:proof)

require "minitest/autorun"

# Two warnings that Proof's code can't fix, which this drops by their text, so every other warning still shows.
# protocol-http 0.72.1, which Falcon loads, assigns a rescued error to a variable it never reads, and Ruby's -w warns of
# it when the server's HTTPS loads. The fiber scheduler reads files through IO::Buffer, and Ruby warns once that
# IO::Buffer is experimental; Proof::Server.serve turns that warning off, and the tests that serve without it see it.
module IgnoredWarnings
  IGNORED = [
    %r{/protocol-http-[^/]+/lib/protocol/http/body/streamable\.rb:\d+: warning: assigned but unused variable},
    /: warning: IO::Buffer is experimental /,
  ].freeze
  private_constant(:IGNORED)

  def warn(message, ...)
    super unless IGNORED.any? { |pattern| pattern.match?(message) }
  end
end
Warning.singleton_class.prepend(IgnoredWarnings)

$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))
require "proof"
