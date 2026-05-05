# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Store
        module Carts
          # Returns the data the Next.js storefront needs to redirect the
          # customer to PayFast.
          #
          #   GET /api/v3/store/carts/:cart_id/payfast/checkout
          #     ?payment_method_id=:pm_id
          #     &return_url=https://shop/order-placed/:cart
          #     &cancel_url=https://shop/checkout/:cart
          #
          # The storefront then renders an auto-submit form with the returned
          # `process_url` + `fields`. Server-to-server ITN still posts to
          # /payfast/itn (unchanged).
          class PayfastCheckoutController < Spree::Api::V3::Store::BaseController
            include Spree::Api::V3::CartResolvable

            before_action :find_cart!

            def show
              payment_method = current_store.payment_methods.find_by(id: params[:payment_method_id]) ||
                               current_store.payment_methods.find_by(type: 'Spree::Gateway::Payfast')

              unless payment_method.is_a?(Spree::Gateway::Payfast)
                return render_error(
                  code: 'payment_method_invalid',
                  message: 'Selected payment method is not PayFast',
                  status: :unprocessable_content
                )
              end

              # Wrap the storefront's URL in our Rails return endpoint. PayFast
              # redirects the customer to Rails first, where we (in sandbox)
              # complete the order, then redirect to the storefront. In prod
              # this gives us a single canonical place to handle return logic
              # and ITN remains the source of truth for completion.
              result = SpreePayfast::BuildCheckoutFormService.new(
                order:          @cart,
                payment_method: payment_method,
                return_url:     wrap_through_rails(:return, params[:return_url].presence),
                cancel_url:     wrap_through_rails(:cancel, params[:cancel_url].presence),
                notify_url:     Rails.application.routes.url_helpers.spree_payfast_itn_url(host: itn_host)
              ).call

              render json: {
                process_url:  result[:process_url],
                fields:       result[:fields],
                payment_id:   result[:payment_id],
                m_payment_id: result[:m_payment_id]
              }
            rescue StandardError => e
              Rails.logger.error("[PayFast API] checkout build failed: #{e.class} #{e.message}")
              render_error(code: 'payfast_build_failed', message: e.message, status: :unprocessable_content)
            end

            private

            def render_error(code:, message:, status:)
              render json: { error: { code: code, message: message } }, status: status
            end

            # ITN URL must be publicly reachable. Default to the request's host;
            # if you sit behind a proxy that strips it, set
            # Rails.application.routes.default_url_options[:host] in config.
            def itn_host
              Rails.application.routes.default_url_options[:host] || request.host_with_port
            end

            # Build a Rails-side URL that wraps the storefront destination.
            # PayFast hits Rails (which can complete the order in sandbox),
            # then Rails 302s to the storefront URL.
            def wrap_through_rails(action, storefront_url)
              return nil if storefront_url.blank?
              base = action == :return ?
                Rails.application.routes.url_helpers.spree_payfast_return_url(host: itn_host) :
                Rails.application.routes.url_helpers.spree_payfast_cancel_url(host: itn_host)
              "#{base}?dest=#{CGI.escape(storefront_url)}"
            end
          end
        end
      end
    end
  end
end
