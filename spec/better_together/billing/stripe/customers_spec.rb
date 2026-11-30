# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

RSpec.describe BetterTogether::Billing::Stripe::Customers do
  let(:client) { FakeStripeClient.new }
  let(:pay_customer) { instance_double(Pay::Customer, id: 5, processor_id: nil, update!: true) }
  let(:buyer) { instance_double(BetterTogether::Person, name: 'Sam', id: 'p-1', add_payment_processor: pay_customer) }
  let(:order) { instance_double(BetterTogether::Billing::Order, buyer:, buyer_id: 'p-1', buyer_email: 'sam@example.test') }
  let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: BetterTogether::Platform.new, processor: :stripe) }

  it 'creates the Stripe customer once, under a key tied to the Pay customer, and remembers its id' do
    id = described_class.new(client).stripe_id(order:, context:)

    expect(client.customers.calls.first).to include(params: { email: 'sam@example.test', name: 'Sam',
                                                              metadata: { 'bt_person_id' => 'p-1' } },
                                                    opts: { idempotency_key: 'customer:5' })
    expect(pay_customer).to have_received(:update!).with(processor_id: id)
  end

  it 'reuses a customer that already has a Stripe id' do
    allow(pay_customer).to receive(:processor_id).and_return('cus_9')

    expect(described_class.new(client).stripe_id(order:, context:)).to eq('cus_9')
    expect(client.customers.calls).to be_empty
  end
end
