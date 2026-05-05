# frozen_string_literal: true

# app/services/spree/payfast_refund_service.rb
#
# PayFast API authentication uses an MD5 signature in a custom header. The
# signature input is built the same way as the form signature (sorted key=value
# pairs URL-encoded, optional passphrase appended), but for the API path it's
# sorted ALPHABETICALLY rather than in OUTBOUND_FIELD_ORDER.
#
# Required headers per PayFast API docs:
#   merchant-id : your merchant id
#   version     : v1
#   timestamp   : ISO 8601 with timezone
#   signature   : MD5 of merchant-id=...&passphrase=... (alphabetical)
#
# See: https://developers.payfast.co.za/api

require 'net/http'

module Spree
  class PayfastRefundService
    API_BASE_PRODUCTION = 'https://api.payfast.co.za'
    API_BASE_SANDBOX    = 'https://api.payfast.co.za' # PayFast uses the same API host with ?testing=true

    def initialize(gateway)
      @gateway = gateway
    end

    # `pf_payment_id` is the value PayFast sent us in the original ITN.
    # `amount_cents` is what Spree wants refunded (int, cents).
    def refund(pf_payment_id:, amount_cents:)
      timestamp = Time.now.utc.iso8601

      payload = {
        'amount' => amount_cents.to_i,
        'reason' => "Spree refund for #{pf_payment_id}"
      }

      headers = {
        'merchant-id' => @gateway.preferred_merchant_id,
        'version'     => 'v1',
        'timestamp'   => timestamp
      }

      # Build alphabetical signature input over headers + body.
      sig_input = headers.merge(payload)
      headers['signature'] = build_api_signature(sig_input)

      uri = URI.parse(api_url("/refunds/#{pf_payment_id}"))
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) do |http|
        req = Net::HTTP::Post.new(uri.request_uri, headers.merge('Content-Type' => 'application/x-www-form-urlencoded'))
        req.body = URI.encode_www_form(payload)
        http.request(req)
      end

      if response.is_a?(Net::HTTPSuccess)
        ActiveMerchant::Billing::Response.new(true, 'Refund processed', { body: response.body }, authorization: pf_payment_id)
      else
        ActiveMerchant::Billing::Response.new(false, "PayFast refund HTTP #{response.code}: #{response.body}")
      end
    end

    private

    # PayFast's refund API uses the same host for sandbox and live;
    # sandbox is enabled by appending ?testing=true to the request.
    def api_url(path)
      url = "#{API_BASE_PRODUCTION}#{path}"
      url += '?testing=true' if @gateway.preferred_sandbox_mode
      url
    end

    def build_api_signature(params_hash)
      sorted = params_hash.sort.to_h
      query  = URI.encode_www_form(sorted)
      query += "&passphrase=#{URI.encode_www_form_component(@gateway.preferred_passphrase)}" if @gateway.preferred_passphrase.present?
      Digest::MD5.hexdigest(query)
    end
  end
end
