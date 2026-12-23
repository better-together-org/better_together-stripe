# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

RSpec.describe BetterTogether::Billing::Stripe::SubscriptionPrice do
  let(:subscription) do
    { items: { object: 'list', has_more: false,
               data: [{ id: 'si_addon', price: { id: 'price_addon' } }, { id: 'si_plan', price: { id: 'price_1' } }] } }
  end
  let(:fake) { FakeStripeClient.new(subscription:) }
  let(:updates) { fake.subscriptions.calls.select { |call| call[:verb] == :update } }

  def change(from: 'price_1', to: 'price_2') = described_class.new(fake).call('sub_1', from:, to:, idempotency_key: 'key')

  it 'moves only the line at the old price, without proration' do
    change

    expect(updates.pluck(:params)).to eq([{ items: [{ id: 'si_plan', price: 'price_2' }], proration_behavior: 'none' }])
  end

  it 'does nothing when the subscription is already at the new price' do
    expect(change(from: 'price_2', to: 'price_1')).to be(true)
    expect(updates).to be_empty
  end

  it 'refuses when no line is at the old price' do
    expect { change(from: 'price_9') }.to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError)
  end
end
