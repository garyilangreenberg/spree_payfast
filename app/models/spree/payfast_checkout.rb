# frozen_string_literal: true

# app/models/spree/payfast_checkout.rb
#
# Spree expects every Spree::Payment to have a payment source. For card
# gateways this is Spree::CreditCard. PayFast doesn't give us card details —
# the shopper enters them on PayFast's site — so we use this lightweight
# stand-in. It exists mainly to record the PayFast transaction identifiers
# we get back via ITN, so admins can trace a Spree payment to a PayFast
# transaction in the PayFast dashboard.

module Spree
  class PayfastCheckout < Spree::Base
    # We use a real DB table for this (created by the install generator's
    # migration) so we can index pf_payment_id for lookups during ITN.
    self.table_name = 'spree_payfast_checkouts'

    has_many :payments, as: :source, class_name: 'Spree::Payment'

    # PayFast's m_payment_id (our merchant payment ref) and pf_payment_id
    # (PayFast's internal id, returned in ITN).
    validates :m_payment_id, presence: true

    # Spree calls these on the source during checkout summary rendering.
    def name
      'PayFast'
    end

    def actions
      %w[capture void credit]
    end

    def can_capture?(_payment)
      false # PayFast captures on their side; ITN drives state.
    end

    def can_void?(payment)
      payment.pending?
    end

    def can_credit?(payment)
      payment.completed? && payment.credit_allowed.positive?
    end

    # Spree::Payment#processing? and friends call these on the source.
    # We don't store profiles (PayFast keeps them on their side), so return nil.
    def gateway_customer_profile_id; end
    def gateway_payment_profile_id;  end
  end
end
