# frozen_string_literal: true

# spec/services/spree/payfast_signature_service_spec.rb
#
# Unit specs for the signature service. The signature is the easiest
# thing to break and the hardest thing to debug in production, so it
# deserves the most testing.
#
# Run with:
#   bundle exec rspec spec/services/spree/payfast_signature_service_spec.rb

require 'spec_helper'

RSpec.describe Spree::PayfastSignatureService do
  describe '#sign_outbound' do
    it 'computes a stable MD5 with no passphrase' do
      service = described_class.new(passphrase: nil)
      params = {
        'merchant_id'  => '10000100',
        'merchant_key' => '46f0cd694581a',
        'amount'       => '100.00',
        'item_name'    => 'Test Item'
      }
      sig = service.sign_outbound(params)
      expect(sig).to match(/\A[a-f0-9]{32}\z/)
    end

    it 'changes when passphrase is added' do
      params = { 'merchant_id' => '10000100', 'amount' => '100.00' }
      no_pass = described_class.new(passphrase: nil).sign_outbound(params)
      with_pass = described_class.new(passphrase: 'secret').sign_outbound(params)
      expect(no_pass).not_to eq(with_pass)
    end

    it 'omits empty fields from the signature input' do
      params = { 'merchant_id' => '10000100', 'amount' => '100.00', 'cell_number' => '' }
      service = described_class.new(passphrase: nil)
      # Same signature with or without the empty cell_number in the input.
      expect(service.sign_outbound(params)).to eq(
        service.sign_outbound(params.except('cell_number'))
      )
    end
  end

  describe '#sign_inbound' do
    it 'excludes the signature field itself' do
      service = described_class.new(passphrase: nil)
      with_sig = service.sign_inbound(
        'm_payment_id' => 'abc', 'amount_gross' => '100.00', 'signature' => 'shouldnotmatter'
      )
      without_sig = service.sign_inbound(
        'm_payment_id' => 'abc', 'amount_gross' => '100.00'
      )
      expect(with_sig).to eq(without_sig)
    end
  end
end
