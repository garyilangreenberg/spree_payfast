# frozen_string_literal: true

# config/initializers/spree_payfast.rb
#
# Most PayFast configuration lives in the Spree admin (Settings -> Payment
# Methods -> Edit -> PayFast). The initializer is here for things you want
# tracked in source control or driven by environment variables.
#
# A common pattern: set the PayFast credentials per-environment via ENV,
# then have the gateway record in the database read them at boot via a
# rake task or seed. Or — simpler — just configure via the Spree admin in
# each environment.
#
# The block below is OPTIONAL. Uncomment if you want to override defaults
# globally.

# Rails.application.config.after_initialize do
#   # Example: force-disable sandbox in production regardless of admin setting.
#   if Rails.env.production?
#     Spree::Gateway::Payfast.find_each do |gw|
#       gw.update_column(:preferences, gw.preferences.merge(sandbox_mode: false))
#     end
#   end
# end

# ENVIRONMENT VARIABLES we recommend you set (and reference from your
# secrets manager / docker-compose / k8s secrets):
#
#   PAYFAST_MERCHANT_ID
#   PAYFAST_MERCHANT_KEY
#   PAYFAST_PASSPHRASE          (optional but strongly recommended)
#   PAYFAST_SANDBOX_MODE        ("true" / "false")
#
# These are NOT read automatically — you set them on the PaymentMethod
# record via the admin UI or a seed task. See db/seeds/payfast.rb
# (sample) in the gem README.
