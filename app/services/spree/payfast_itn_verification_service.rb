# frozen_string_literal: true

# app/services/spree/payfast_itn_verification_service.rb
#
# ITN security has FOUR independent checks per PayFast's spec. We do all
# four and only mark a payment paid if every check passes:
#
#   1. SIGNATURE — recompute the MD5 signature of the posted params and
#      compare to what PayFast sent in the `signature` field.
#
#   2. SOURCE IP — the request's remote IP must resolve via PayFast's
#      published hostnames (configurable; can be disabled if you're behind
#      a CDN that hides client IPs).
#
#   3. AMOUNT MATCH — the `amount_gross` PayFast tells us the shopper
#      paid must exactly match the order total we expected. Catches
#      tampering of the form fields client-side.
#
#   4. SERVER VALIDATE — POST the entire received params hash back to
#      PayFast's /eng/query/validate endpoint. PayFast responds with
#      "VALID" if they actually sent it, or "INVALID" otherwise. This
#      is our defence against a forged ITN that somehow had a valid
#      signature.

require 'net/http'
require 'resolv'

module Spree
  class PayfastItnVerificationService
    Result = Struct.new(:valid?, :reason, keyword_init: true)

    def initialize(gateway:, params:, remote_ip:, expected_amount:)
      @gateway          = gateway
      @params           = params.to_h.with_indifferent_access
      @remote_ip        = remote_ip
      @expected_amount  = expected_amount
    end

    def call
      check_signature   or return fail_result('signature mismatch')
      check_source_ip   or return fail_result('source IP not in PayFast allow-list')
      check_amount      or return fail_result('amount mismatch')
      check_server_side or return fail_result('PayFast server-side validate returned INVALID')

      Result.new(valid?: true, reason: nil)
    end

    private

    def check_signature
      signer = Spree::PayfastSignatureService.new(passphrase: @gateway.preferred_passphrase)
      computed = signer.sign_inbound(@params)
      received = @params['signature'].to_s.downcase

      # Constant-time comparison to avoid timing attacks (paranoid, but free).
      ActiveSupport::SecurityUtils.secure_compare(computed, received)
    end

    def check_source_ip
      return true unless @gateway.preferred_verify_itn_source_ip

      # Resolve each whitelisted host to its IPs and check membership.
      # We re-resolve on every call rather than caching because PayFast's
      # IPs can change. If you have lots of ITN volume and DNS lookups
      # become a bottleneck, cache with a short TTL (1-5 min).
      allowed_ips = SpreePayfast::ITN_VALID_HOSTS.flat_map do |host|
        Resolv.getaddresses(host)
      rescue Resolv::ResolvError
        []
      end

      allowed_ips.include?(@remote_ip)
    end

    def check_amount
      gross = BigDecimal(@params['amount_gross'].to_s)
      expected = BigDecimal(@expected_amount.to_s)
      gross == expected
    end

    def check_server_side
      uri = URI.parse(@gateway.itn_validate_url)

      # Strip our own `signature` field? — NO. PayFast's docs say to post
      # the entire ITN payload back, including signature. We just URL-encode
      # what we got.
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 10) do |http|
        req = Net::HTTP::Post.new(uri.request_uri)
        req['Content-Type'] = 'application/x-www-form-urlencoded'
        # Re-encode the params PayFast sent us, dropping nil values.
        req.body = URI.encode_www_form(@params.reject { |_, v| v.nil? })
        http.request(req)
      end

      response.body.to_s.strip.upcase == 'VALID'
    rescue StandardError => e
      Rails.logger.error("[PayFast ITN] server-side validate failed: #{e.class}: #{e.message}")
      false
    end

    def fail_result(reason)
      Result.new(valid?: false, reason: reason)
    end
  end
end
