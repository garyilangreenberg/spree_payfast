# frozen_string_literal: true

# Migration created by `rails g spree_payfast:install`.
# Stores per-payment PayFast metadata so we can map ITN callbacks back to
# the originating Spree::Payment, and so admins can search by either our
# m_payment_id or PayFast's pf_payment_id.

class CreateSpreePayfastCheckouts < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_payfast_checkouts do |t|
      # Our reference, generated at checkout time. Must be unique per payment.
      t.string  :m_payment_id, null: false

      # PayFast's internal reference. Populated when ITN arrives.
      t.string  :pf_payment_id

      # Last-known status from PayFast. Mirrors payment_status field in ITN:
      # COMPLETE, FAILED, PENDING, CANCELLED.
      t.string  :payment_status

      t.timestamps
    end

    add_index :spree_payfast_checkouts, :m_payment_id, unique: true
    add_index :spree_payfast_checkouts, :pf_payment_id
  end
end
