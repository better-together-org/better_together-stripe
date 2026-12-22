# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

# A subscription's Checkout Session has no payment intent, so its charge is found through the first invoice.
RSpec.describe 'Stripe subscription payment charges' do # rubocop:disable RSpec/DescribeClass
  include_context 'with orders fixtures'

  let(:stripe_adapter) { BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake }) }
  let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: host_platform, processor: :stripe) }
  let(:order) { place_order }
  let(:payment) do
    BetterTogether::Billing::Payments::Create.call(order:, processor: 'stripe', amount_cents: 4500, idempotency_key: 'req-1')
                                             .tap { |created| created.update!(processor_session_reference: 'cs_1') }
  end
  let(:session) do
    { id: 'cs_1', status: 'complete', payment_status: 'paid', mode: 'subscription', amount_total: 4500, subscription: 'sub_1',
      metadata: { 'bt_payment_id' => payment.id.to_s }, payment_intent: nil, invoice: 'in_1' }
  end
  let(:invoice_payments) do
    [{ invoice: 'in_1', status: 'paid', payment: { type: 'payment_intent', payment_intent: { id: 'pi_1', latest_charge: 'ch_1' } } }]
  end
  let(:fake) do
    FakeStripeClient.new(session:, invoice_payments:, session_list: [session], refund: { id: 're_1', charge: 'ch_1', amount: 1000 },
                         charge: { payment_intent: 'pi_1' },
                         invoice: { billing_reason: 'subscription_create', parent: { subscription_details: { subscription: 'sub_1' } } })
  end

  before { BetterTogether::Billing.register_processor(:stripe, -> { stripe_adapter }) }

  def process(type, object, attempts: BetterTogether::Billing::Stripe::Events::PAY_SYNC_ATTEMPTS)
    event = create(:better_together_billing_event, processor: 'stripe', event_type: "stripe.#{type}", attempt_count: attempts,
                                                   payload: { 'id' => SecureRandom.hex(4), 'data' => { 'object' => object } })
    stripe_adapter.process_event(event:, context:)
  end

  def complete_session(**)
    process('checkout.session.completed', { 'id' => 'cs_1', 'metadata' => { 'bt_payment_id' => payment.id.to_s } }, **)
  end

  it 'saves the charge of the first invoice as the reference, never the session id' do
    complete_session

    expect(payment.reload).to have_attributes(status: 'succeeded', processor_reference: 'ch_1')
  end

  it 'links the charge Pay mirrored' do
    customer = Pay::Customer.create!(owner: buyer, platform: host_platform, processor: 'stripe', processor_id: 'cus_1')
    pay_charge = Pay::Stripe::Charge.create!(customer:, processor_id: 'ch_1', amount: 4500, currency: 'usd')

    complete_session

    expect(payment.reload.pay_charge_id).to eq(pay_charge.id)
  end

  it 'waits for Pay to mirror the charge when the session event arrives first' do
    expect(complete_session(attempts: 0)).to have_attributes(status: :retry, retry_reason: 'pay_charge_missing')
  end

  describe 'a payment saved with the session id' do
    before { BetterTogether::Billing::Payments::Succeed.call(payment, reference: 'cs_1', amount_cents: 4500) }

    it 'refunds the charge, not the session, and repairs the payment' do
      stripe_adapter.refund(context:, payment_reference: 'cs_1', amount_cents: 1000, currency: 'USD', idempotency_key: 'ref-1')

      expect(fake.refunds.calls.sole[:params]).to eq(charge: 'ch_1', amount: 1000)
      expect(payment.reload.processor_reference).to eq('ch_1')
    end

    it 'matches a refund made in the Stripe dashboard' do
      expect(process('refund.created', { 'id' => 're_1' })).to have_attributes(status: :processed, outcome_kind: :refund_issued)
      expect(payment.reload.processor_reference).to eq('ch_1')
      expect(payment.refunds.sole.amount_cents).to eq(1000)
    end

    it 'leaves a renewal charge unmatched' do
      renewal = FakeStripeClient.new(refund: { id: 're_1', charge: 'ch_9' }, charge: { payment_intent: 'pi_9' },
                                     invoice_payments:, invoice: { billing_reason: 'subscription_cycle' })
      other = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { renewal })
      event = create(:better_together_billing_event, processor: 'stripe', event_type: 'stripe.refund.created',
                                                     payload: { 'id' => 'evt_9', 'data' => { 'object' => { 'id' => 're_1' } } })

      expect(other.process_event(event:, context:).status).to eq(:ignored)
      expect(payment.reload.processor_reference).to eq('cs_1')
    end

    it 'refuses a refund when Stripe has no charge for it' do
      empty = FakeStripeClient.new(session:, invoice_payments: [])
      other = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { empty })

      expect do
        other.refund(context:, payment_reference: 'cs_1', amount_cents: 1000, currency: 'USD', idempotency_key: 'ref-1')
      end.to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError)
      expect(empty.refunds.calls).to be_empty
    end
  end
end
