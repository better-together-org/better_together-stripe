# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

RSpec.describe BetterTogether::Billing::Stripe::Checkout do
  let(:client) { FakeStripeClient.new }
  let(:customers) { instance_double(BetterTogether::Billing::Stripe::Customers, stripe_id: 'cus_1') }
  let(:checkout) { described_class.new(client, customers:) }
  let(:order) { Struct.new(:id, :expires_at).new('order-1', 72.hours.from_now) }
  let(:payment) { Struct.new(:currency, :processor_session_reference).new('CAD', nil) }
  let(:linked) { BetterTogether::Billing::CheckoutLine.new(ref: 'l1', quantity: 2, processor_price_id: 'price_1', recurring: true) }
  let(:inline) do
    price = BetterTogether::Billing::InlinePrice.new(amount_cents: 2500, currency: 'CAD', interval: 'one_time', interval_count: 1,
                                                     name: 'Ticket', description: 'Front row')
    BetterTogether::Billing::CheckoutLine.new(ref: 'l2', quantity: 1, price_data: price)
  end
  let(:arguments) do
    { context: nil, order:, payment:, success_url: 'https://app.test/orders/1/return?locale=en', cancel_url: 'https://app.test/orders/1',
      idempotency_key: 'checkout:p1', metadata: { bt_order_id: 'order-1', bt_payment_id: 7 }, tax_cents: 325, mode: :payment,
      lines: [inline] }
  end

  def sent = client.checkout.sessions.calls.first

  describe '#create' do
    it 'returns the session as core expects it, with the tax it asked Stripe to charge' do
      session = checkout.create(**arguments)

      expect(session).to have_attributes(url: 'https://checkout.stripe.test/c/pay', tax_cents: 325)
      expect(session.reference).to start_with('session_')
    end

    it 'sends the idempotency key, the customer and the order reference' do
      checkout.create(**arguments)

      expect(sent[:opts]).to eq(idempotency_key: 'checkout:p1')
      expect(sent[:params]).to include(customer: 'cus_1', mode: 'payment', client_reference_id: 'order-1')
    end

    it 'asks Stripe to append the session id to the return address under the neutral parameter' do
      checkout.create(**arguments)

      expect(sent[:params][:success_url]).to eq('https://app.test/orders/1/return?locale=en&checkout_session={CHECKOUT_SESSION_ID}')
    end

    it 'turns Adaptive Pricing off, so Stripe offers only the order currency and the total core worked out' do
      checkout.create(**arguments)
      checkout.create(**arguments, lines: [linked], mode: :subscription)

      expect(client.checkout.sessions.calls.pluck(:params)).to all(include(adaptive_pricing: { enabled: false }))
    end

    it 'puts the tax on its own line so Stripe charges exactly what core worked out' do
      checkout.create(**arguments)
      items = sent[:params][:line_items]

      expect(items.first[:price_data]).to include(currency: 'cad', unit_amount: 2500)
      expect(items.last).to include(quantity: 1, price_data: a_hash_including(unit_amount: 325))
      expect(items.size).to eq(2)
    end

    it 'adds no tax line when there is no tax to add' do
      checkout.create(**arguments, tax_cents: 0)

      expect(sent[:params][:line_items].size).to eq(1)
    end

    it 'sends a catalog price by id' do
      checkout.create(**arguments, lines: [linked], mode: :subscription)

      expect(sent[:params][:line_items].first).to eq(price: 'price_1', quantity: 2)
    end

    it 'carries metadata onto the payment intent, or the subscription, as strings' do
      checkout.create(**arguments)
      checkout.create(**arguments, lines: [linked], mode: :subscription)
      one_time, recurring = client.checkout.sessions.calls.pluck(:params)

      expect(one_time[:payment_intent_data]).to eq(metadata: { 'bt_order_id' => 'order-1', 'bt_payment_id' => '7' })
      expect(recurring[:subscription_data][:metadata]).to include('bt_payment_id' => '7')
    end

    it 'lets the session follow the order hold but never past what Stripe allows' do
      checkout.create(**arguments)

      expect(sent[:params][:expires_at]).to be_within(5).of((23.hours.from_now + 59.minutes).to_i)
    end

    it 'leaves the expiry to Stripe when the order is about to lapse' do
      order.expires_at = 10.minutes.from_now
      checkout.create(**arguments)

      expect(sent[:params]).not_to have_key(:expires_at)
    end
  end

  describe '#status' do
    it 'reports what Stripe says and nothing else' do
      client = FakeStripeClient.new(session: { payment_status: 'paid', status: 'complete' })

      expect(described_class.new(client, customers:).status('cs_1')).to eq(status: 'paid', session_status: 'complete')
    end
  end

  describe '#release' do
    it 'expires a session that can still be paid, under the key core gave' do
      checkout.release('cs_1', idempotency_key: 'release:7')

      expect(client.checkout.sessions.calls.pluck(:verb)).to eq(%i[retrieve expire])
      expect(client.checkout.sessions.calls.last[:opts]).to eq(idempotency_key: 'release:7')
    end

    it 'leaves a session that is already complete alone' do
      client = FakeStripeClient.new(session: { status: 'complete' })
      described_class.new(client, customers:).release('cs_1', idempotency_key: 'release:7')

      expect(client.checkout.sessions.calls.pluck(:verb)).to eq([:retrieve])
    end

    it 'does nothing without a session' do
      checkout.release(nil, idempotency_key: 'release:7')

      expect(client.checkout.sessions.calls).to be_empty
    end
  end
end
