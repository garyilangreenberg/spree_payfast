# Docker setup for spree_payfast

This guide assumes you already have a Dockerised Spree 5.4 app. It covers integrating `spree_payfast` for both development (local gem path) and production (git ref or built gem).

## Development: mount the gem as a path source

If you're iterating on the gem itself, mount it into the Spree app container so changes are picked up without rebuilding.

### docker-compose.yml

```yaml
version: '3.8'

services:
  app:
    build: .
    volumes:
      - .:/app
      # Mount the gem source so Bundler's `path:` source resolves and
      # changes inside spree_payfast are reflected on the next request.
      - ../spree_payfast:/gems/spree_payfast
    ports:
      - "3000:3000"
    environment:
      RAILS_ENV: development
      DATABASE_URL: postgres://spree:spree@db/spree_development
      REDIS_URL: redis://redis:6379/0
      # PayFast sandbox credentials (per developers.payfast.co.za/docs#testing)
      PAYFAST_MERCHANT_ID: "10000100"
      PAYFAST_MERCHANT_KEY: "46f0cd694581a"
      PAYFAST_PASSPHRASE: "jt7NOE43FZPn"
      PAYFAST_SANDBOX_MODE: "true"
      # Required so generated notify_url / return_url have the right host:
      RAILS_HOST: "your-subdomain.ngrok.io"
    depends_on:
      - db
      - redis

  db:
    image: postgres:16
    environment:
      POSTGRES_USER: spree
      POSTGRES_PASSWORD: spree
      POSTGRES_DB: spree_development
    volumes:
      - pgdata:/var/lib/postgresql/data

  redis:
    image: redis:7

  # OPTIONAL: ngrok sidecar so PayFast's ITN can reach you in dev.
  # You'll need an NGROK_AUTHTOKEN. Free tier is fine for testing.
  ngrok:
    image: ngrok/ngrok:latest
    environment:
      NGROK_AUTHTOKEN: ${NGROK_AUTHTOKEN}
    command: http app:3000 --log stdout
    ports:
      - "4040:4040"   # ngrok web UI for grabbing the public URL
    depends_on:
      - app

volumes:
  pgdata:
```

### Gemfile

```ruby
# Pick whichever line matches your situation:

# Development with mounted source:
gem 'spree_payfast', path: '/gems/spree_payfast'

# Pin to a git tag in CI / staging:
# gem 'spree_payfast', git: 'https://github.com/uth/spree_payfast.git', tag: 'v0.1.0'

# Production from a private gem server:
# gem 'spree_payfast', '~> 0.1.0'
```

### Configure host for URL helpers

The gateway's redirect form posts a `notify_url` and `return_url` built from your Rails default URL options. In `config/environments/development.rb` (or via an initializer):

```ruby
Rails.application.routes.default_url_options = {
  host: ENV.fetch('RAILS_HOST', 'localhost:3000'),
  protocol: ENV.fetch('RAILS_PROTOCOL', 'https')
}
```

After `docker compose up`, visit `http://localhost:4040` to grab the ngrok public URL, then set `RAILS_HOST=<that-subdomain>.ngrok.io` and restart the app container.

## Production

For production, prefer building the gem and serving it from a private gem server (Gemfury, packagecloud, GitHub Packages) or pinning to a git tag.

### Dockerfile

A minimal production Dockerfile fragment for a Spree app using this gem:

```dockerfile
FROM ruby:3.4-slim

RUN apt-get update -qq && apt-get install -y \
    build-essential libpq-dev nodejs git curl \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY Gemfile Gemfile.lock ./

# If using a private gem source, configure auth before bundle install.
# Example: ARG BUNDLE_RUBYGEMS__PKG_GITHUB_COM
# ENV BUNDLE_RUBYGEMS__PKG_GITHUB_COM=$BUNDLE_RUBYGEMS__PKG_GITHUB_COM

RUN bundle config set --local without 'development test' \
 && bundle install --jobs 4 --retry 3

COPY . .

RUN bundle exec rails assets:precompile

EXPOSE 3000
CMD ["bundle", "exec", "rails", "server", "-b", "0.0.0.0"]
```

### Production docker-compose example

```yaml
services:
  app:
    image: your-registry/spree-app:latest
    environment:
      RAILS_ENV: production
      RAILS_LOG_TO_STDOUT: "true"
      RAILS_SERVE_STATIC_FILES: "true"
      DATABASE_URL: ${DATABASE_URL}
      REDIS_URL: ${REDIS_URL}
      RAILS_HOST: shop.example.com
      RAILS_PROTOCOL: https
      # NEVER bake credentials into the image. Inject at runtime.
      PAYFAST_MERCHANT_ID: ${PAYFAST_MERCHANT_ID}
      PAYFAST_MERCHANT_KEY: ${PAYFAST_MERCHANT_KEY}
      PAYFAST_PASSPHRASE: ${PAYFAST_PASSPHRASE}
      PAYFAST_SANDBOX_MODE: "false"
    ports:
      - "3000:3000"
```

The actual gateway credentials are stored on the `Spree::PaymentMethod` record (preferences hash), not read from ENV at request time. Use a one-shot seed task to seed them:

### One-shot seed: lib/tasks/spree_payfast_seed.rake

```ruby
namespace :spree_payfast do
  desc 'Create or update the PayFast payment method from ENV vars'
  task seed: :environment do
    pm = Spree::PaymentMethod.find_or_initialize_by(type: 'Spree::Gateway::Payfast')
    pm.name = 'PayFast'
    pm.description = 'Pay securely via PayFast'
    pm.active = true
    pm.display_on = 'both'
    pm.preferences = pm.preferences.merge(
      merchant_id:  ENV.fetch('PAYFAST_MERCHANT_ID'),
      merchant_key: ENV.fetch('PAYFAST_MERCHANT_KEY'),
      passphrase:   ENV['PAYFAST_PASSPHRASE'],
      sandbox_mode: ENV.fetch('PAYFAST_SANDBOX_MODE', 'false') == 'true'
    )
    pm.save!
    puts "PayFast payment method #{pm.persisted? ? 'updated' : 'created'} (id=#{pm.id})"
  end
end
```

Run on first deploy:

```bash
docker compose run --rm app bundle exec rails spree_payfast:seed
```

## Reverse proxy / Load balancer notes

The ITN endpoint MUST receive the original PayFast IP in `request.remote_ip` for the source-IP check to pass. If you're behind nginx, Caddy, ALB, Cloudflare, etc.:

### nginx

```nginx
location / {
  proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  proxy_set_header X-Real-IP $remote_addr;
  proxy_pass http://app:3000;
}
```

### Cloudflare

The default `X-Forwarded-For` from Cloudflare lists the client first. Rails picks the rightmost trusted proxy by default. If you have issues, either:

- Add Cloudflare's IP ranges to `Rails.application.config.action_dispatch.trusted_proxies`
- Or untick **Verify ITN Source IP** on the gateway and rely on signature + server-side validate (still secure)

## Health check for the ITN endpoint

PayFast doesn't health-check, but you should monitor it. Add to your healthchecks:

```bash
# Should respond 405 (POST-only) or 422, never 5xx
curl -I https://shop.example.com/payfast/itn
```

## Common pitfalls in containers

| Issue | Fix |
|---|---|
| `notify_url` is `http://localhost:3000/...` | Set `RAILS_HOST` and `default_url_options` |
| ITN signature always fails in prod but works in dev | Passphrase env var has trailing whitespace — strip it |
| `Net::OpenTimeout` on validate roundtrip | Container's outbound DNS or egress is blocked |
| `ActiveRecord::RecordNotFound: spree_payfast_checkouts` | Forgot to run `db:migrate` after deploy |
