# frozen_string_literal: true

# spree_payfast.gemspec
# Standard Spree extension gemspec.
# Bumping the version here is what triggers Bundler to pull a new build into your app.

require_relative 'lib/spree_payfast/version'

Gem::Specification.new do |s|
  s.name        = 'spree_payfast'
  s.version     = SpreePayfast::VERSION
  s.summary     = 'PayFast payment gateway for Spree Commerce'
  s.description = 'Adds the PayFast (South Africa) payment gateway to Spree, ' \
                  'including Onsite/Iframe redirect, ITN (Instant Transaction Notification) ' \
                  'verification, sandbox mode, and refund support.'
  s.license     = 'BSD-3-Clause'

  s.author      = 'Uni-Tech Holdings'
  s.email       = 'dev@uth.co.za'
  s.homepage    = 'https://github.com/uth/spree_payfast'

  # Spree 5.x ships on Ruby 3.2+. Set a sensible floor; runs fine on 3.3, 3.4, and (eventually) 4.0.
  s.required_ruby_version = '>= 3.2.0'

  s.files       = Dir['{app,config,db,lib}/**/*', 'LICENSE', 'README.md']
  s.test_files  = Dir['spec/**/*']
  s.require_paths = ['lib']

  # Match Spree 5.4.x. Loosen the upper bound only after testing.
  s.add_dependency 'spree_core', '>= 5.4.0', '< 6.0'
  s.add_dependency 'spree_admin', '>= 5.4.0', '< 6.0'

  # PayFast ITN posts back form-encoded; we use Net::HTTP from stdlib for verification,
  # so no extra HTTP client gem is needed.

  s.add_development_dependency 'rspec-rails'
  s.add_development_dependency 'webmock'
end
