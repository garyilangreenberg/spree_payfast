#!/usr/bin/env bash
#
# install_into_spree.sh — bolt spree_payfast onto a fresh Spree starter project.
#
# Run from the root of a Spree starter app (the directory that contains
# docker-compose.yml using ghcr.io/spree/spree:latest). The script is
# idempotent: re-running it on an already-installed app is a no-op.
#
# Usage:
#   ./install_into_spree.sh                       # install from default git ref
#   PAYFAST_GEM_GIT=... PAYFAST_GEM_REF=v0.1.1 ./install_into_spree.sh
#   PAYFAST_GEM_PATH=/abs/path/to/spree_payfast ./install_into_spree.sh   # local source
#
# Env knobs (all optional):
#   PAYFAST_GEM_GIT   Git URL of the gem (default: https://github.com/uth/spree_payfast.git)
#   PAYFAST_GEM_REF   Tag or branch (default: main)
#   PAYFAST_GEM_PATH  Absolute path to gem source. If set, beats GIT — the
#                     directory will be COPYed into the image at build time.
#   SKIP_BUILD=1      Patch files but don't run docker compose
#   SKIP_DB=1         Patch + build but don't run install generator/migrate

set -euo pipefail

PAYFAST_GEM_GIT="${PAYFAST_GEM_GIT:-https://github.com/uth/spree_payfast.git}"
PAYFAST_GEM_REF="${PAYFAST_GEM_REF:-main}"
PAYFAST_GEM_PATH="${PAYFAST_GEM_PATH:-}"

# ---- helpers ----------------------------------------------------------------

c_blue()  { printf "\033[34m%s\033[0m\n" "$*"; }
c_green() { printf "\033[32m%s\033[0m\n" "$*"; }
c_yellow(){ printf "\033[33m%s\033[0m\n" "$*"; }
c_red()   { printf "\033[31m%s\033[0m\n" "$*" >&2; }
die()     { c_red "ERROR: $*"; exit 1; }
step()    { c_blue ">> $*"; }

# ---- 0. sanity checks -------------------------------------------------------

step "Checking prerequisites"
command -v docker >/dev/null || die "docker not installed"
docker compose version >/dev/null 2>&1 || die "docker compose v2 not available"

[[ -f docker-compose.yml ]] || die "Run from the root of a Spree project (no docker-compose.yml here)"

if [[ -n "$PAYFAST_GEM_PATH" ]]; then
  [[ -d "$PAYFAST_GEM_PATH" ]] || die "PAYFAST_GEM_PATH '$PAYFAST_GEM_PATH' is not a directory"
  [[ -f "$PAYFAST_GEM_PATH/spree_payfast.gemspec" ]] || die "No spree_payfast.gemspec at $PAYFAST_GEM_PATH"
fi

c_green "OK"

# ---- 1. write/patch the Dockerfile ------------------------------------------

step "Writing Dockerfile (extends ghcr.io/spree/spree:latest)"

if [[ -n "$PAYFAST_GEM_PATH" ]]; then
  # Local source: stage a copy under ./spree_payfast and COPY it in.
  if [[ "$(realpath "$PAYFAST_GEM_PATH")" != "$(realpath ./spree_payfast 2>/dev/null || echo /)" ]]; then
    rm -rf ./spree_payfast
    cp -R "$PAYFAST_GEM_PATH" ./spree_payfast
  fi

  cat > Dockerfile <<'DOCKERFILE'
FROM ghcr.io/spree/spree:latest

USER root
RUN apt-get update -qq && apt-get install -y --no-install-recommends git \
 && rm -rf /var/lib/apt/lists/*

COPY --chown=rails:rails spree_payfast /gems/spree_payfast

RUN echo "" >> /rails/Gemfile \
 && echo "gem 'spree_payfast', path: '/gems/spree_payfast', glob: 'spree_payfast.gemspec'" >> /rails/Gemfile \
 && cd /rails && BUNDLE_DEPLOYMENT=0 bundle install

USER rails
DOCKERFILE
else
  # Git source: bundle install pulls it from the URL at build time.
  cat > Dockerfile <<DOCKERFILE
FROM ghcr.io/spree/spree:latest

USER root
RUN apt-get update -qq && apt-get install -y --no-install-recommends git \\
 && rm -rf /var/lib/apt/lists/*

RUN echo "" >> /rails/Gemfile \\
 && echo "gem 'spree_payfast', git: '${PAYFAST_GEM_GIT}', ref: '${PAYFAST_GEM_REF}', glob: 'spree_payfast.gemspec'" >> /rails/Gemfile \\
 && cd /rails && BUNDLE_DEPLOYMENT=0 bundle install

USER rails
DOCKERFILE
fi

c_green "  -> Dockerfile written"

# ---- 2. write a sane .dockerignore (only if missing) ------------------------

if [[ ! -f .dockerignore ]]; then
  step "Writing .dockerignore"
  cat > .dockerignore <<'EOF'
backend/
apps/
node_modules/
data.ms/
meili_data/
dumps/
**/.git/
**/.DS_Store
spree_payfast/spree_payfast/
spree_payfast/spec/
EOF
  c_green "  -> .dockerignore written"
fi

# ---- 3. patch docker-compose.yml: image: -> build:, add gem mount (path mode)

step "Patching docker-compose.yml"

# Convert `image: ghcr.io/spree/spree:...` (in the x-app anchor) to a build context.
if grep -qE '^[[:space:]]*image:[[:space:]]*ghcr\.io/spree/spree' docker-compose.yml; then
  # macOS/Linux portable in-place edit via perl
  perl -i -pe 's|^(\s*)image:\s*ghcr\.io/spree/spree[^\n]*|$1build:\n$1  context: .\n$1  dockerfile: Dockerfile|' docker-compose.yml
  c_green "  -> switched x-app from image: to build:"
else
  c_yellow "  -> docker-compose.yml already builds locally (skipping)"
fi

# In path-mode dev, mount ./spree_payfast on web + worker so edits go live
# without rebuilding. Only added if not already present.
if [[ -n "$PAYFAST_GEM_PATH" ]] && ! grep -q '/gems/spree_payfast' docker-compose.yml; then
  perl -i -pe '
    BEGIN { $injected_web = 0; $injected_worker = 0 }
    if (!$injected_web && /^(\s+)- storage_data:\/rails\/storage\s*$/) {
      print;
      print "$1- ./spree_payfast:/gems/spree_payfast\n";
      $injected_web = 1;
      $_ = "";
    } elsif (!$injected_worker && /^(\s+)- storage_data:\/rails\/storage\s*$/) {
      print;
      print "$1- ./spree_payfast:/gems/spree_payfast\n";
      $injected_worker = 1;
      $_ = "";
    }
  ' docker-compose.yml
  c_green "  -> added live-edit mounts on web + worker"
fi

# ---- 4. build & start -------------------------------------------------------

if [[ "${SKIP_BUILD:-}" == "1" ]]; then
  c_yellow "SKIP_BUILD=1 — stopping here. Run 'docker compose up --build -d' to continue."
  exit 0
fi

step "Stopping any running stack"
docker compose down 2>/dev/null || true

step "Building image (this is fast — extends prebuilt Spree image)"
docker compose build web

step "Starting stack"
docker compose up -d

step "Waiting for web to become healthy (up to 90s)"
for i in $(seq 1 18); do
  status="$(docker compose ps --format '{{.Service}} {{.Health}}' 2>/dev/null | awk '$1=="web"{print $2}')"
  [[ "$status" == "healthy" ]] && break
  sleep 5
done
[[ "$status" == "healthy" ]] || die "web container did not become healthy. Check: docker compose logs web"

c_green "  -> web is healthy"

# ---- 5. run install generator + migrate -------------------------------------

if [[ "${SKIP_DB:-}" == "1" ]]; then
  c_yellow "SKIP_DB=1 — skipping install generator and migration."
else
  step "Running spree_payfast install generator"
  docker compose exec -T web bin/rails g spree_payfast:install

  step "Running db:migrate"
  docker compose exec -T web bin/rails db:migrate

  step "Restarting web + worker to pick up the new payment method"
  docker compose restart web worker
fi

# ---- 6. done ----------------------------------------------------------------

cat <<'DONE'

============================================================
  spree_payfast installed.
============================================================

Next steps:

  1. Open http://localhost:3000/admin
  2. Log in (default seed admin: spree@example.com / spree123)
  3. Settings -> Payment Methods -> New Payment Method
  4. Choose type: Spree::Gateway::Payfast
  5. Fill in Merchant ID / Merchant Key / Passphrase
     (sandbox creds: 10000100 / 46f0cd694581a)
  6. Tick "Sandbox Mode" until you go live
  7. Save and set Active

ITN webhook URL is:
  https://YOUR_HOST/payfast/itn

For local ITN testing use ngrok:
  ngrok http 3000
  then set RAILS_HOST=<your-subdomain>.ngrok.io in .env
  and add to config/environments/development.rb:
    Rails.application.routes.default_url_options =
      { host: ENV['RAILS_HOST'], protocol: 'https' }

============================================================
DONE
