# Step-by-step install guide

A walkthrough for adding `spree_payfast` to a fresh Spree 5.4 + Rails 8.1 app.

## 1. Add the gem

If you have the gem locally (e.g. you've cloned it next to your Spree app):

```ruby
# Gemfile
gem 'spree_payfast', path: '../spree_payfast'
```

Or via git:

```ruby
gem 'spree_payfast', git: 'https://github.com/uth/spree_payfast.git', branch: 'main'
```

Then:

```bash
bundle install
```

## 2. Run the install generator

```bash
bin/rails g spree_payfast:install
bin/rails db:migrate
```

You should see:

- A new migration `db/migrate/<timestamp>_create_spree_payfast_checkouts.rb`
- A new initializer `config/initializers/spree_payfast.rb`
- A new table `spree_payfast_checkouts` after migrate

## 3. Configure URL options

PayFast needs to POST ITN callbacks to a publicly reachable URL. The gem builds those URLs from Rails's default URL options.

In `config/environments/production.rb`:

```ruby
Rails.application.routes.default_url_options = {
  host: 'shop.example.com',
  protocol: 'https'
}
```

For development with ngrok:

```ruby
# config/environments/development.rb
Rails.application.routes.default_url_options = {
  host: ENV.fetch('NGROK_HOST', 'localhost:3000'),
  protocol: ENV.fetch('NGROK_HOST') ? 'https' : 'http'
}
```

## 4. Set up the payment method in Spree admin

1. Visit `/admin/payment_methods/new`
2. **Type:** select `Spree::Gateway::Payfast`
3. **Name:** `PayFast`
4. **Description:** `Pay securely via PayFast`
5. **Display on:** `Both`
6. **Active:** ✅
7. Save, then on the edit screen fill **Preferences:**
   - **Merchant ID:** your PayFast merchant ID (`10000100` for sandbox)
   - **Merchant Key:** your merchant key (`46f0cd694581a` for sandbox)
   - **Passphrase:** your passphrase (`jt7NOE43FZPn` for sandbox testing)
   - **Sandbox Mode:** ✅ for testing, ☐ for production
   - **Verify ITN Source IP:** ✅ unless you're behind a CDN that masks IPs
8. Save

## 5. Test a sandbox payment

1. Add a product to cart
2. Check out
3. On the payment step, select PayFast
4. Click **Place Order**
5. You should see the "Redirecting to PayFast..." page briefly, then PayFast's hosted checkout
6. Pay with PayFast's [sandbox test cards](https://developers.payfast.co.za/docs#testing)
7. You'll be returned to your Spree order page
8. Check `Rails.logger` for `[PayFast ITN]` lines confirming the webhook fired
9. The order should be marked `complete` and the payment `completed`

## 6. Verify the webhook

```bash
# Find the latest payment
bin/rails runner 'p Spree::Payment.last.attributes'

# Should show state=completed, response_code=<pf_payment_id>
```

If the payment is stuck in `processing`:

- Check your app logs for `[PayFast ITN]`
- If nothing appears: PayFast's POST never reached you. Test the URL is publicly reachable
- If you see `verification failed`: read the reason and check the troubleshooting section in README.md

## 7. Switch to production

When ready:

1. In the admin, edit the PayFast payment method
2. Untick **Sandbox Mode**
3. Replace the sandbox merchant_id/merchant_key/passphrase with your real ones
4. Save
5. Process a real low-value transaction to confirm

## 8. (Optional) Seed the gateway from ENV

For repeatable deploys, add a rake task — see `docs/DOCKER.md` for `lib/tasks/spree_payfast_seed.rake`. Then:

```bash
bin/rails spree_payfast:seed
```

This is the recommended pattern for staging/CI environments where you don't want to click through the admin UI.

## 9. Refunds

Test the refund flow on a sandbox transaction:

1. Go to the completed order in the admin
2. Click **Payments** → the PayFast payment → **Refund**
3. Enter the amount and submit
4. The PayFast API call happens server-side; you'll see success or the error message

## Done

If anything misbehaves, check:

- `tail -f log/development.log | grep PayFast`
- The PayFast dashboard's "Transactions" view to see what they received
- The README's Troubleshooting section
