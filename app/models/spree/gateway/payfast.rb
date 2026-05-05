# frozen_string_literal: true

# app/models/spree/gateway/payfast.rb
#
# Spree::Gateway::Payfast is the Spree-side representation of the PayFast
# payment provider. Each Spree::PaymentMethod has one of these subclasses
# attached, and the admin UI exposes the `preferences` declared below as
# editable fields under Admin -> Settings -> Payment Methods -> Edit.
#
# IMPORTANT — How PayFast differs from a typical AM (ActiveMerchant) gateway:
#
#   PayFast is a *redirect* gateway, not a server-to-server card vault. The
#   shopper is redirected to PayFast's hosted page, pays there, and PayFast
#   confirms the result via an ITN (Instant Transaction Notification) webhook
#   posted to our server. There is no `purchase` API call we make from Rails
#   that immediately captures funds — the source of truth is the ITN.
#
#   Because of this, we DON'T implement #purchase / #authorize the way an AM
#   gateway does. Instead, Spree's checkout flow hands off to a controller
#   that builds the PayFast form and redirects. The payment stays in
#   `processing` until ITN confirms it, at which point we mark it `completed`.
#
#   Refunds, however, ARE done via PayFast's REST API and we implement
#   #credit / #void below for that path.

module Spree
  class Gateway::Payfast < Gateway
    # ---- Admin-editable preferences --------------------------------------
    # These appear as fields in the Spree admin gateway form. The values are
    # stored in spree_payment_methods.preferences (serialized hash).
    #
    # NEVER hard-code real merchant credentials here. The admin form is the
    # right place; for staging we read from ENV via the install generator.

    preference :merchant_id,   :string
    preference :merchant_key,  :string
    preference :passphrase,    :string  # optional but STRONGLY recommended for ITN signature
    preference :sandbox_mode,  :boolean, default: true

    # PayFast supports an "email confirmation" toggle that emails the merchant
    # on every successful payment. Useful in dev, noisy in production.
    preference :email_confirmation,         :boolean, default: false
    preference :confirmation_address,       :string

    # When true, we verify ITN callbacks against the PayFast IP allow-list.
    # Disable only if you're behind a CDN / load balancer that masks the
    # remote IP and you can't recover the original.
    preference :verify_itn_source_ip,       :boolean, default: true

    # ---- Spree integration hooks -----------------------------------------

    # Display name in the admin payment methods dropdown.
    def self.display_name
      'PayFast'
    end

    # Hide the credit-card fields in the standard Spree checkout. PayFast
    # collects payment details on its own hosted page, so we don't need
    # Spree's card form.
    def source_required?
      false
    end

    # We do NOT auto-capture inside Rails. PayFast's ITN drives capture,
    # so Spree should treat the payment as pending until ITN flips it.
    def auto_capture?
      false
    end

    # Spree calls #payment_profiles_supported? to decide whether to show the
    # "store this card" option. PayFast handles tokenization on their side
    # via their "tokenization" feature, but we don't expose that here.
    def payment_profiles_supported?
      false
    end

    # Which payment source class Spree should use. Since we don't store cards,
    # we use a lightweight source — Spree::PayfastCheckout — see model below.
    def payment_source_class
      Spree::PayfastCheckout
    end

    def method_type
      'payfast'
    end

    # ---- Endpoint helpers -------------------------------------------------

    # Returns the correct PayFast process URL based on sandbox preference.
    # The checkout controller uses this as the form `action`.
    def process_url
      preferred_sandbox_mode ? SpreePayfast::SANDBOX_PROCESS_URL : SpreePayfast::PRODUCTION_PROCESS_URL
    end

    # ITN validation URL — PayFast docs require us to POST the received
    # ITN params back to this URL and check we get "VALID" in the body.
    # See: https://developers.payfast.co.za/docs#step_4_confirm_payment
    def itn_validate_url
      if preferred_sandbox_mode
        'https://sandbox.payfast.co.za/eng/query/validate'
      else
        'https://www.payfast.co.za/eng/query/validate'
      end
    end

    # ---- Refunds (server-to-server) --------------------------------------
    #
    # PayFast supports refunds via their authenticated API. Spree calls
    # #credit when an admin issues a refund on a completed payment. The
    # `response_code` arg is the PayFast pf_payment_id we stored when ITN
    # confirmed the payment.
    def credit(amount_in_cents, _source, response_code, _gateway_options = {})
      Spree::PayfastRefundService.new(self).refund(
        pf_payment_id: response_code,
        amount_cents: amount_in_cents
      )
    rescue StandardError => e
      ActiveMerchant::Billing::Response.new(false, "PayFast refund failed: #{e.message}")
    end

    # Void is treated as refund for PayFast (no separate auth/capture split).
    def void(response_code, _gateway_options = {})
      ActiveMerchant::Billing::Response.new(true, 'Void acknowledged (handled via refund flow)', {}, authorization: response_code)
    end
  end
end
