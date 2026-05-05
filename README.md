# Spree PayFast

A PayFast (South Africa) payment gateway for Spree Commerce 5.4+, supporting Spree 5.4.x on Rails 8.1.

This gem implements the redirect/iframe checkout flow with full Instant Transaction Notification (ITN) verification, sandbox mode, and refunds via the PayFast API.

## Requirements

- Ruby 3.2+
- Rails 8.1+
- Spree 5.4.0 — < 6.0
- A PayFast merchant account ([sign up](https://www.payfast.co.za/))

## Features

- Hosted PayFast checkout via redirect (auto-submitting form)
- Full ITN verification: signature + source IP + amount match + server-side validate roundtrip
- Sandbox mode toggle (per payment method record, configurable in Spree admin)
- Optional passphrase support (strongly recommended for production)
- Refunds via PayFast API v1 (admins issue refunds from the standard Spree admin UI)
- Configurable email confirmations
- No client-side card collection — PCI scope is minimised

## Installation

### 1. Add to Gemfile

```ruby
# Gemfile
gem 'spree_payfast', git: 'https://github.com/uth/spree_payfast.git', branch: 'main'
```

Or for a local path during development:

```ruby
gem 'spree_payfast', path: '../spree_payfast'
```

Then:

```bash
bundle install
```

### 2. Run the install generator

```bash
bin/rails g spree_payfast:install
bin/rails db:migrate
```

This creates:

- `db/migrate/<timestamp>_create_spree_payfast_checkouts.rb`
- `config/initializers/spree_payfast.rb`

### 3. Configure the payment method in Spree admin

1. Log into the Spree admin
2. Go to **Settings → Payment Methods → New Payment Method**
3. Select **Spree::Gateway::Payfast** as the type
4. Fill in:
   - **Merchant ID** — from your PayFast dashboard
   - **Merchant Key** — from your PayFast dashboard
   - **Passphrase** — optional but recommended; must match what you've set in your PayFast account
   - **Sandbox Mode** — tick this for staging/dev
   - **Email Confirmation** + **Confirmation Address** — optional
   - **Verify ITN Source IP** — leave on unless you're behind a CDN that masks the client IP
5. Save and set the payment method to **Active**

## Sandbox / Testing

PayFast provides a sandbox at `sandbox.payfast.co.za`. Use these standard sandbox credentials when testing:

- **Merchant ID:** `10000100`
- **Merchant Key:** `46f0cd694581a`

These work with any test buyer details on the sandbox PayFast checkout page. PayFast also publishes test card numbers — see <https://developers.payfast.co.za/docs#testing>.

When **Sandbox Mode** is checked on the payment method, the gateway will:

- Submit the form to `https://sandbox.payfast.co.za/eng/process`
- Validate ITN against `https://sandbox.payfast.co.za/eng/query/validate`
- Hit `?testing=true` on the API for refunds

### Testing ITN locally

PayFast's ITN webhook posts to a public URL. For local development you need a tunnel:

```bash
# Using ngrok
ngrok http 3000

# Then in the Spree admin, set up a payment method whose notify_url
# resolves to your ngrok URL. The gem builds notify_url from
# Rails.application.routes.default_url_options[:host], so set that:
```

In `config/environments/development.rb`:

```ruby
Rails.application.routes.default_url_options[:host] = 'your-subdomain.ngrok.io'
Rails.application.routes.default_url_options[:protocol] = 'https'
```

## Configuration reference

All of these are set on the `Spree::Gateway::Payfast` record via the admin UI (under **Preferences**):

| Preference | Type | Default | Description |
|---|---|---|---|
| `merchant_id` | string | — | PayFast merchant ID |
| `merchant_key` | string | — | PayFast merchant key |
| `passphrase` | string | nil | Optional. Must match the passphrase set in your PayFast dashboard |
| `sandbox_mode` | boolean | true | Use sandbox endpoints if true |
| `email_confirmation` | boolean | false | Tell PayFast to email a confirmation on each payment |
| `confirmation_address` | string | nil | Email address to receive confirmations |
| `verify_itn_source_ip` | boolean | true | Verify ITN POST originates from PayFast's IPs |

## How the flow works

```
Shopper clicks "Place Order" on Spree payment step
  └─> CheckoutControllerDecorator detects PayFast selected
      └─> Redirect to /payfast/checkout
          └─> PayfastController#checkout builds signed form
              └─> Auto-submits POST to PayFast's process URL
                  └─> Shopper completes payment on PayFast
                      ├─> Shopper redirected back to /payfast/return  (UI only)
                      └─> PayFast posts ITN to /payfast/itn          (source of truth)
                          └─> PayfastItnVerificationService runs 4 checks
                              └─> If valid + payment_status=COMPLETE,
                                  Spree::Payment.complete! and order advances
```

The shopper-facing redirect to `/payfast/return` is **purely cosmetic**. We never trust its query parameters. Funds are confirmed only by the ITN webhook.

## ITN security model

Every ITN is checked against:

1. **Signature** — recomputed locally with our passphrase and compared (constant-time) to the `signature` field PayFast posted.
2. **Source IP** — request remote IP must resolve to one of PayFast's known hosts (configurable).
3. **Amount match** — `amount_gross` from PayFast must equal `order.total` exactly.
4. **Server-side validate** — we POST the entire ITN payload back to PayFast's `/eng/query/validate` and require a `VALID` response.

Only if all four pass do we mark the payment complete. Any failure logs to `Rails.logger` at `warn` level with the reason.

## Refunds

In the Spree admin, on a completed order's payment, click **Refund**. The gem calls `Spree::PayfastRefundService` which authenticates against the PayFast REST API using the documented `merchant-id` / `version` / `timestamp` / `signature` headers and POSTs to `/refunds/<pf_payment_id>`.

The `pf_payment_id` is whatever PayFast returned to us in the original ITN; we store it in `spree_payfast_checkouts.pf_payment_id` and copy it into `Spree::Payment#response_code` so Spree's refund flow can find it.

## Docker setup

See `docs/DOCKER.md` for adding this gem to a Dockerised Spree app, including:

- Mounting the gem during development
- ENV variables for credentials
- Setting up an ngrok-style tunnel sidecar for ITN webhooks
- Production deployment notes

## Troubleshooting

**"PayFast returned INVALID on validate roundtrip"**
99% of the time this is a passphrase mismatch. Make sure the passphrase set on the Spree gateway record exactly matches what's in your PayFast dashboard (or that both are blank).

**"Signature mismatch"**
Check parameter order and URL encoding. The signer in this gem follows PayFast's spec exactly (RFC 1738 form encoding, OUTBOUND_FIELD_ORDER for outbound, posted-field-order for inbound). If you've added custom fields, append them to `OUTBOUND_FIELD_ORDER` in `payfast_signature_service.rb`.

**"Source IP not in PayFast allow-list"**
You're likely behind a load balancer or CDN. Either:
- Configure your reverse proxy to set `X-Forwarded-For` correctly so `request.remote_ip` resolves to the real PayFast server, or
- Untick **Verify ITN Source IP** and rely on the other three checks (still secure — signature + server-side validate are very strong on their own).

**Payments stay in `processing` forever**
ITN isn't reaching your app. Check:
1. The notify_url is publicly reachable (curl it from outside)
2. No firewall is blocking PayFast's outbound IPs
3. `Rails.logger` for `[PayFast ITN]` entries

## License

BSD-3-Clause.
