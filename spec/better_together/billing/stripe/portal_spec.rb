# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

RSpec.describe BetterTogether::Billing::Stripe::Adapter, '#create_portal_session' do # rubocop:disable RSpec/SpecFilePathFormat
  include_context 'with orders fixtures'

  let(:stripe_adapter) { described_class.new(client_factory: ->(_context, **) { fake }) }
  let(:fake) { FakeStripeClient.new(charge:) }
  let(:charge) { {} }
  let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: host_platform, processor: :stripe) }
  let(:return_url) { 'https://example.test/billing' }

  describe '#create_portal_session' do
    it 'opens the portal for the buyer\'s Stripe customer and sends them back afterwards' do
      Pay::Customer.create!(owner: buyer, platform: host_platform, processor: 'stripe', processor_id: 'cus_1')

      url = stripe_adapter.create_portal_session(context:, owner: buyer, return_url:)

      expect(url).to eq('https://billing.stripe.test/p/s_1')
      expect(fake.billing_portal.sessions.calls.sole[:params]).to eq(customer: 'cus_1', return_url:)
    end

    it 'has nothing to open before the buyer has paid' do
      expect { stripe_adapter.create_portal_session(context:, owner: buyer, return_url:) }
        .to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError, /no billing account/)
    end

    it 'does not open another platform\'s customer' do
      other = create(:better_together_platform)
      Pay::Customer.create!(owner: buyer, platform: other, processor: 'stripe', processor_id: 'cus_other')

      expect { stripe_adapter.create_portal_session(context:, owner: buyer, return_url:) }
        .to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError)
      expect(fake.billing_portal.sessions.calls).to be_empty
    end
  end

  describe '#receipt_url' do
    let(:payment) { instance_double(BetterTogether::Billing::Payment, processor_reference: 'ch_1') }

    it 'returns the hosted receipt of the charge' do
      expect(stripe_adapter.receipt_url(context:, payment:)).to eq('https://pay.stripe.test/receipts/r_1')
    end

    it 'returns nothing for an address that is not https' do
      fake = FakeStripeClient.new(charge: { receipt_url: 'http://pay.stripe.test/r' })
      other = described_class.new(client_factory: ->(_context, **) { fake })

      expect(other.receipt_url(context:, payment:)).to be_nil
    end

    it 'returns nothing when the payment has no charge yet' do
      expect(stripe_adapter.receipt_url(context:,
                                        payment: instance_double(BetterTogether::Billing::Payment,
                                                                 processor_reference: nil))).to be_nil
    end

    it 'returns nothing, rather than failing the page, when Stripe is down' do
      allow(fake.charges).to receive(:retrieve).and_raise(Stripe::APIConnectionError.new('down'))

      expect(stripe_adapter.receipt_url(context:, payment:)).to be_nil
    end
  end
end
