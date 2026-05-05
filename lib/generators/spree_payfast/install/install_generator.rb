# frozen_string_literal: true

# lib/generators/spree_payfast/install/install_generator.rb
#
# Run with:
#   bin/rails g spree_payfast:install
#
# Does the following:
#   1. Copies the migration that creates spree_payfast_checkouts table.
#   2. Drops a sample initializer the user can edit.
#   3. Reminds the user to run db:migrate.

module SpreePayfast
  module Generators
    class InstallGenerator < Rails::Generators::Base
      source_root File.expand_path('templates', __dir__)

      desc 'Installs SpreePayfast: copies migration and initializer.'

      def copy_migration
        # We use Rails' migration timestamp generator so the user can run this
        # multiple times without clobbering. Prevent duplicate migrations:
        existing = Dir[Rails.root.join('db', 'migrate', '*_create_spree_payfast_checkouts.rb')]
        if existing.any?
          say_status('skipped', 'Migration already exists', :yellow)
        else
          timestamp = Time.now.utc.strftime('%Y%m%d%H%M%S')
          template 'create_spree_payfast_checkouts.rb',
                   "db/migrate/#{timestamp}_create_spree_payfast_checkouts.rb"
        end
      end

      def copy_initializer
        template 'spree_payfast.rb', 'config/initializers/spree_payfast.rb'
      end

      def show_readme
        say "\n========================================================="
        say 'SpreePayfast installed.'
        say '========================================================='
        say "\nNext steps:"
        say '  1. Run:  bin/rails db:migrate'
        say '  2. Set ENV vars (see config/initializers/spree_payfast.rb)'
        say '  3. In Spree admin: Settings -> Payment Methods -> New -> PayFast'
        say "  4. ITN webhook URL is: https://YOUR_HOST/payfast/itn\n"
      end
    end
  end
end
