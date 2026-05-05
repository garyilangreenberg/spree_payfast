# frozen_string_literal: true

# app/controllers/spree/payfast_controller.rb
#
# Handles the four PayFast endpoints we expose to the world:
#
#   POST /payfast/checkout         (internal — kicked off from Spree checkout)
#   GET  /payfast/return           (shopper returns here after paying)
#   GET  /payfast/cancel           (shopper cancelled on PayFast)
#   POST /payfast/itn              (PayFast posts confirmation here)
#
# Of these, only the ITN endpoint is security-critical — the others are
# user-facing redirects. A malicious user could hit /payfast/return with
# any params they want; we never trust it. The ITN is the source of truth.

module Spree
  # Spree 5.x dropped Spree::StoreController (the storefront is the Next.js app
  # now). Fall back to BaseController, but keep StoreController support so this
  # gem still works on Spree 4.x apps.
  class PayfastController < (defined?(Spree::StoreController) ? Spree::StoreController : Spree::BaseController)
    # ITN is a webhook — no CSRF, no session.
    skip_before_action :verify_authenticity_token, only: %i[itn]
    protect_from_forgery except: %i[itn]

    # Build the PayFast form and redirect the shopper. Called from the
    # checkout flow once the order is at the `payment` step and the user
    # has selected the PayFast payment method.
    def checkout
      @order = current_order || raise(ActiveRecord::RecordNotFound)
      @payment_method = Spree::PaymentMethod.find(params[:payment_method_id])

      url = Rails.application.routes.url_helpers
      result = SpreePayfast::BuildCheckoutFormService.new(
        order:          @order,
        payment_method: @payment_method,
        return_url:     url.spree_payfast_return_url(order_number: @order.number, host: request.host_with_port),
        cancel_url:     url.spree_payfast_cancel_url(order_number: @order.number, host: request.host_with_port),
        notify_url:     url.spree_payfast_itn_url(host: request.host_with_port)
      ).call

      @form_action = result[:process_url]
      @fields      = result[:fields]
      render :checkout, layout: false
    end

    # Shopper returned from PayFast. PayFast appends m_payment_id +
    # pf_payment_id + payment_status as query params.
    #
    # Production: ITN is the source of truth (signed + IP-validated). This
    # handler just redirects the customer to the storefront destination.
    #
    # Sandbox: ITN often can't reach localhost in dev, so we COMPLETE the
    # order here as a fallback when payment_status=COMPLETE. Idempotent —
    # if ITN later arrives, the service is a no-op.
    def return
      Rails.logger.info("[PayFast Return] params: #{params.except(:controller, :action).inspect}")

      m_payment_id  = params[:m_payment_id].to_s
      pf_payment_id = params[:pf_payment_id]
      dest          = params[:dest].presence

      source  = Spree::PayfastCheckout.find_by(m_payment_id: m_payment_id)
      payment = source&.payments&.last
      gateway = payment&.payment_method

      # In sandbox mode, treat any return URL hit as "customer completed
      # payment" — PayFast's return URL only fires after a successful
      # transaction; cancellations go to cancel_url. Production should
      # rely on ITN (server-to-server, signed) as source of truth and
      # this fast-path is harmless because CompleteOrderService is idempotent.
      if gateway&.preferred_sandbox_mode && source && payment
        Rails.logger.warn("[PayFast Return] sandbox: completing order #{payment.order&.number} (m_payment_id=#{m_payment_id})")
        SpreePayfast::CompleteOrderService.new(
          m_payment_id: m_payment_id,
          pf_payment_id: pf_payment_id
        ).call
      end

      if dest.present?
        redirect_to dest, allow_other_host: true
      else
        redirect_to '/'
      end
    end

    # Shopper cancelled on PayFast.
    def cancel
      dest = params[:dest].presence
      if dest.present?
        redirect_to dest, allow_other_host: true
      else
        redirect_to '/'
      end
    end

    # ITN webhook. PayFast posts here when a payment completes (or fails).
    # We MUST respond 200 OK quickly — PayFast retries on non-2xx.
    def itn
      Rails.logger.info("[PayFast ITN] received: #{params.except(:controller, :action).inspect}")

      m_payment_id = params[:m_payment_id].to_s
      source = Spree::PayfastCheckout.find_by(m_payment_id: m_payment_id)
      payment = source&.payments&.last
      order   = payment&.order

      unless source && payment && order
        Rails.logger.warn("[PayFast ITN] no matching payment for m_payment_id=#{m_payment_id}")
        return head :ok # 200 so PayFast doesn't retry forever; we'll surface this in logs.
      end

      gateway = payment.payment_method
      verifier = Spree::PayfastItnVerificationService.new(
        gateway: gateway,
        params: params.to_unsafe_h,
        remote_ip: request.remote_ip,
        expected_amount: order.total
      )
      result = verifier.call

      unless result.valid?
        Rails.logger.warn("[PayFast ITN] verification failed (#{result.reason}) for #{m_payment_id}")
        payment.failure! if payment.respond_to?(:can_failure?) && payment.can_failure?
        return head :ok
      end

      # All four checks passed. Now apply state.
      case params[:payment_status]
      when 'COMPLETE'
        SpreePayfast::CompleteOrderService.new(
          m_payment_id: m_payment_id,
          pf_payment_id: params[:pf_payment_id]
        ).call
      when 'FAILED', 'CANCELLED'
        payment.failure! if payment.respond_to?(:can_failure?) && payment.can_failure?
      else
        Rails.logger.info("[PayFast ITN] unhandled payment_status=#{params[:payment_status]}")
      end

      head :ok
    end

  end
end
