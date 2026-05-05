# frozen_string_literal: true

# lib/spree_payfast.rb
#
# Top-level entry point. Rails autoloads everything under app/ via the Engine
# below, so this file only needs to:
#   1. require the version constant
#   2. require the Engine
#   3. expose any module-level helpers we want available globally
require 'spree_payfast/version'
require 'spree_payfast/engine'

module SpreePayfast
  # Module-level convenience: the live PayFast endpoint.
  PRODUCTION_PROCESS_URL = 'https://www.payfast.co.za/eng/process'
  SANDBOX_PROCESS_URL    = 'https://sandbox.payfast.co.za/eng/process'

  # PayFast posts ITN callbacks from a known set of IPs. We allow-list these
  # in the ITN controller for extra defence in depth on top of the
  # signature + server-side validation roundtrip.
  #
  # PayFast publishes these and may add more — keep this list in sync with
  # https://developers.payfast.co.za/docs#step_4_confirm_payment
  ITN_VALID_HOSTS = %w[
    www.payfast.co.za
    sandbox.payfast.co.za
    w1w.payfast.co.za
    w2w.payfast.co.za
  ].freeze
end
