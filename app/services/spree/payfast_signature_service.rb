# frozen_string_literal: true

# app/services/spree/payfast_signature_service.rb
#
# PayFast authenticates form posts (outbound) and ITN callbacks (inbound)
# with an MD5 signature over the URL-encoded querystring of the params.
#
# THE RULES (gotchas that bite people — read carefully):
#
#   1. ONLY include parameters that have a non-empty value. Empty strings
#      are excluded entirely from the signature input. PayFast's own docs
#      are explicit on this.
#
#   2. Use the parameter ORDER PayFast specifies (for outbound) — do NOT
#      sort alphabetically. For ITN (inbound) we use the order PayFast
#      sent us, which means we must iterate the params hash in the order
#      it arrived. Rails' params hash preserves insertion order so this
#      works, but if you ever serialise/deserialise the params, preserve
#      that order.
#
#   3. URL-encode using RFC 1738 (form encoding), NOT RFC 3986. The
#      practical difference: spaces become "+", not "%20". Ruby's
#      URI.encode_www_form does the right thing. CGI.escape ALSO does +
#      for spaces, so either is fine, but DO NOT use URI.encode_www_form_component
#      naively for everything because it differs.
#
#   4. The passphrase, if set on the merchant account, is appended as
#      &passphrase=<urlencoded passphrase> to the signature string.
#      It is NOT included as a form field, only in the signature.
#
#   5. Hash is MD5, lowercase hex.
#
# Get any of those wrong and PayFast silently rejects the form post or
# returns INVALID on the ITN validate roundtrip.

module Spree
  class PayfastSignatureService
    # Outbound parameter order, per PayFast docs:
    # https://developers.payfast.co.za/docs#checkout_page
    # Keep this list in sync if PayFast adds new fields you want to use.
    OUTBOUND_FIELD_ORDER = %w[
      merchant_id
      merchant_key
      return_url
      cancel_url
      notify_url
      name_first
      name_last
      email_address
      cell_number
      m_payment_id
      amount
      item_name
      item_description
      custom_int1 custom_int2 custom_int3 custom_int4 custom_int5
      custom_str1 custom_str2 custom_str3 custom_str4 custom_str5
      email_confirmation
      confirmation_address
      payment_method
    ].freeze

    def initialize(passphrase: nil)
      # nil passphrase is valid (some merchant accounts don't have one set).
      # If your account DOES have a passphrase set in the PayFast dashboard,
      # you MUST set it here or every signature will be rejected.
      @passphrase = passphrase.presence
    end

    # Build the signature for an outbound form post.
    # `params` is the hash of fields you're about to render in the form.
    def sign_outbound(params)
      ordered = OUTBOUND_FIELD_ORDER.each_with_object({}) do |key, h|
        value = params[key] || params[key.to_sym]
        next if value.nil?

        str = value.to_s.strip
        next if str.empty?

        h[key] = str
      end

      build_signature(ordered)
    end

    # Build the signature for an inbound ITN callback. `params` is the
    # hash of fields PayFast posted to us. We iterate them in the order
    # they arrived (NOT in OUTBOUND_FIELD_ORDER — ITN has its own field
    # set including pf_payment_id, payment_status, etc.).
    #
    # We exclude the `signature` field itself (obviously) and any blank
    # values.
    def sign_inbound(params)
      filtered = params.each_with_object({}) do |(k, v), h|
        next if k.to_s == 'signature'

        str = v.to_s.strip
        next if str.empty?

        h[k.to_s] = str
      end

      build_signature(filtered)
    end

    private

    def build_signature(ordered_params)
      # Build "key=urlencoded_value&key=urlencoded_value..." string.
      # We use URI.encode_www_form which produces RFC 1738 (space=+).
      query = URI.encode_www_form(ordered_params)

      # Append the passphrase if set, URL-encoded the same way.
      if @passphrase
        query += "&passphrase=#{URI.encode_www_form_component(@passphrase)}"
      end

      Digest::MD5.hexdigest(query)
    end
  end
end
