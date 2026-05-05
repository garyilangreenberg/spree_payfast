# frozen_string_literal: true

# app/controllers/spree/checkout_controller_decorator.rb
#
# When the shopper hits "Place Order" on the payment step and they've
# selected PayFast, we want to redirect them to /payfast/checkout (which
# builds the PayFast form and bounces them off-site) instead of letting
# Spree try to call gateway.purchase! synchronously.
#
# This is the canonical Spree pattern for redirect-style gateways.

module Spree
  module CheckoutControllerDecorator
    def self.prepended(base)
      base.before_action :redirect_to_payfast_if_selected, only: :update
    end

    private

    def redirect_to_payfast_if_selected
      return unless params[:state] == 'payment'
      return unless params.dig(:order, :payments_attributes).present?

      pm_id = params[:order][:payments_attributes].first[:payment_method_id]
      pm = Spree::PaymentMethod.find_by(id: pm_id)
      return unless pm.is_a?(Spree::Gateway::Payfast)

      # Persist the order's payment method choice and address before redirecting,
      # then hand off to PayfastController#checkout.
      @order = current_order
      @order.update(state: 'payment') if @order.state != 'payment'

      # Use a 307 so the POST is preserved if you want; here we just GET-redirect
      # to the PayFast form-builder action with the payment method id.
      redirect_to spree_payfast_checkout_path(payment_method_id: pm.id, order_id: @order.id) and return
    end
  end
end

Spree::CheckoutController.prepend(Spree::CheckoutControllerDecorator) if defined?(Spree::CheckoutController)
