# frozen_string_literal: true

module SpreePayfast
  # Builds the signed form payload that auto-submits to PayFast.
  # Used by both the Rails-rendered controller (Spree 4.x style) and the
  # Store API endpoint (Spree 5.x + Next.js storefront).
  class BuildCheckoutFormService
    # @param order [Spree::Order]
    # @param payment_method [Spree::Gateway::Payfast]
    # @param return_url [String, nil] override (e.g. storefront URL)
    # @param cancel_url [String, nil] override (e.g. storefront URL)
    # @param notify_url [String]      always points back to Rails (PayFast → us)
    def initialize(order:, payment_method:, return_url: nil, cancel_url: nil, notify_url:)
      raise ArgumentError, 'payment_method must be a Spree::Gateway::Payfast' unless payment_method.is_a?(::Spree::Gateway::Payfast)

      @order          = order
      @payment_method = payment_method
      @return_url     = return_url
      @cancel_url     = cancel_url
      @notify_url     = notify_url
    end

    def call
      m_payment_id = generate_m_payment_id
      source = ::Spree::PayfastCheckout.create!(m_payment_id: m_payment_id)

      payment = @order.payments.create!(
        payment_method: @payment_method,
        source:         source,
        amount:         @order.total,
        state:          'checkout'
      )

      fields = build_fields(m_payment_id)
      signer = ::Spree::PayfastSignatureService.new(passphrase: @payment_method.preferred_passphrase)
      fields['signature'] = signer.sign_outbound(fields)

      {
        process_url:  @payment_method.process_url,
        fields:       fields,
        payment_id:   payment.id,
        m_payment_id: m_payment_id
      }
    end

    private

    def generate_m_payment_id
      "spree-#{@order.number}-#{SecureRandom.hex(4)}"
    end

    def build_fields(m_payment_id)
      bill = @order.bill_address || @order.ship_address
      pm   = @payment_method
      {
        'merchant_id'   => pm.preferred_merchant_id,
        'merchant_key'  => pm.preferred_merchant_key,
        'return_url'    => @return_url,
        'cancel_url'    => @cancel_url,
        'notify_url'    => @notify_url,
        'name_first'    => bill&.firstname,
        'name_last'     => bill&.lastname,
        'email_address' => @order.email,
        'cell_number'   => bill&.phone,
        'm_payment_id'  => m_payment_id,
        'amount'        => format('%.2f', @order.total),
        'item_name'     => "Order #{@order.number}",
        'item_description' => "#{::Spree::Store.current&.name || 'Online'} order",
        'email_confirmation'   => pm.preferred_email_confirmation ? '1' : '0',
        'confirmation_address' => pm.preferred_confirmation_address
      }.compact
    end
  end
end
