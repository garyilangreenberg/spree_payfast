# frozen_string_literal: true

# lib/spree_payfast/engine.rb
#
# This is the standard Spree extension Engine pattern. It does three jobs:
#
#   1. Mounts the engine's namespace so app/controllers/spree/payfast_controller.rb,
#      app/models/spree/gateway/payfast.rb, etc. are picked up by Rails autoload.
#
#   2. Registers the PayFast gateway with Spree on boot, so it appears in the
#      admin UI under Settings -> Payment Methods -> New as a selectable
#      "Spree::Gateway::Payfast" provider.
#
#   3. Loads the routes file (config/routes.rb in this gem) which defines the
#      ITN webhook endpoint and the return/cancel URLs.

module SpreePayfast
  class Engine < Rails::Engine
    engine_name 'spree_payfast'

    # We don't isolate the namespace because we want our controllers to live
    # inside the Spree:: namespace and share Spree's helpers/layouts.
    # isolate_namespace SpreePayfast  # <-- intentionally NOT used

    # Standard Spree extension config. Every Spree extension does this.
    config.autoload_paths += %W[#{config.root}/lib]

    initializer 'spree_payfast.add_routes', after: :add_routing_paths do |app|
      app.routes.append do
        # Web (Spree 4.x style + ITN webhook).
        scope '/payfast', as: :spree_payfast do
          post 'checkout', to: 'spree/payfast#checkout', as: :checkout
          get  'return',   to: 'spree/payfast#return',   as: :return
          get  'cancel',   to: 'spree/payfast#cancel',   as: :cancel
          post 'itn',      to: 'spree/payfast#itn',      as: :itn
        end

        # Store API for Next.js / headless storefronts (Spree 5.x).
        # Storefront calls this to get the redirect form fields, then renders
        # an auto-submit POST to PayFast's process_url client-side.
        get '/api/v3/store/carts/:cart_id/payfast/checkout',
            to: 'spree/api/v3/store/carts/payfast_checkout#show',
            as: :api_v3_store_cart_payfast_checkout,
            defaults: { format: :json }
      end
    end

    # Register the gateway with Spree's payment method registry.
    # Spree iterates Rails.application.config.spree.payment_methods to
    # populate the dropdown in the admin UI. Spree itself populates this
    # array inside config.after_initialize, so we must append AFTER that
    # — and at this point app autoload paths are wired up so the constant
    # resolves correctly.
    config.after_initialize do
      Rails.application.config.spree.payment_methods << Spree::Gateway::Payfast
    end

    # Make sure our overrides/decorators load AFTER the host app's classes are ready.
    # This is the standard Spree pattern for safely decorating Spree classes.
    config.to_prepare do
      Dir.glob(SpreePayfast::Engine.root.join('app/**/*_decorator*.rb')).each do |c|
        Rails.configuration.cache_classes ? require(c) : load(c)
      end
    end

    def self.activate
      # Hook for future activation logic (translations, custom callbacks).
    end

    config.to_prepare(&method(:activate).to_proc)
  end
end
