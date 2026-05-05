# frozen_string_literal: true

module SpreePayfast
  # Idempotent: marks the Spree::Payment complete and advances the order to
  # `complete`. Called from BOTH paths:
  #
  #   - ITN webhook (signed + IP-validated) — production source of truth
  #   - Return URL handler (sandbox dev fallback when ITN can't reach localhost)
  #
  # Re-running on an already-complete order is a no-op.
  class CompleteOrderService
    Result = Struct.new(:order, :payment, :status, keyword_init: true)

    def initialize(m_payment_id:, pf_payment_id: nil)
      @m_payment_id  = m_payment_id.to_s
      @pf_payment_id = pf_payment_id
    end

    def call
      source  = ::Spree::PayfastCheckout.find_by(m_payment_id: @m_payment_id)
      payment = source&.payments&.last
      order   = payment&.order

      unless source && payment && order
        Rails.logger.warn("[PayFast] no matching payment for m_payment_id=#{@m_payment_id}")
        return Result.new(status: :not_found)
      end

      if order.completed?
        Rails.logger.info("[PayFast] order #{order.number} already complete, skipping")
        return Result.new(order: order, payment: payment, status: :already_complete)
      end

      ActiveRecord::Base.transaction do
        source.update!(pf_payment_id: @pf_payment_id, payment_status: 'COMPLETE') if @pf_payment_id
        payment.update!(response_code: @pf_payment_id) if @pf_payment_id
        payment.complete! if payment.can_complete?
        order.next! while order.state != 'complete' && order.can_next?
      end

      Rails.logger.info("[PayFast] order #{order.number} completed, payment=#{payment.number}")
      Result.new(order: order, payment: payment, status: :completed)
    end
  end
end
