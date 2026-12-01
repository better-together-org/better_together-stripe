# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

RSpec.describe BetterTogether::Billing::Stripe::Events do
  include_context 'with orders fixtures'

  let(:stripe_adapter) { BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake }) }
  let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: host_platform, processor: :stripe) }
  let(:order) { place_order }
  let(:payment) do
    BetterTogether::Billing::Payments::Create.call(order:, processor: 'stripe', amount_cents: 4500, idempotency_key: 'req-1')
                                             .tap { |created| created.update!(processor_session_reference: 'cs_1') }
  end
  let(:session) do
    { id: 'cs_1', status: 'complete', payment_status: 'paid', mode: 'payment', amount_total: 4500, subscription: nil,
      metadata: { 'bt_payment_id' => payment.id.to_s }, payment_intent: { id: 'pi_1', latest_charge: 'ch_1' } }
  end
  let(:fake) { FakeStripeClient.new(session:) }
  let(:attempts) { 0 }
  let(:event_type) { 'stripe.checkout.session.completed' }
  let(:object) { { 'id' => 'cs_1', 'object' => 'checkout.session', 'metadata' => { 'bt_payment_id' => payment.id.to_s } } }
  let(:payload) { { 'id' => 'evt_1', 'type' => event_type.delete_prefix('stripe.'), 'data' => { 'object' => object } } }
  let(:event) do
    create(:better_together_billing_event, processor: 'stripe', event_type:, attempt_count: attempts, payload:)
  end

  before { BetterTogether::Billing.register_processor(:stripe, -> { stripe_adapter }) }

  def run = stripe_adapter.process_event(event:, context:)

  describe 'a completed session' do
    let(:attempts) { described_class::PAY_SYNC_ATTEMPTS }

    it 'settles the payment from what Stripe says, with the charge as its reference' do
      result = run

      expect(result).to have_attributes(status: :processed, outcome_kind: :payment_succeeded, subject: payment)
      expect(payment.reload).to have_attributes(status: 'succeeded', processor_reference: 'ch_1', amount_cents: 4500)
      expect(order.reload.status).to eq('paid')
    end

    it 'is safe to deliver twice' do
      run

      expect { run }.not_to(change { payment.reload.updated_at })
    end

    it 'grants nothing for a session Stripe has not been paid for' do
      fake = FakeStripeClient.new(session: session.merge(payment_status: 'unpaid'))
      adapter = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake })

      result = adapter.process_event(event:, context:)

      expect(result.outcome_kind).to eq(:payment_processing)
      expect(payment.reload.status).to eq('pending')
    end

    it 'ignores a session whose payment id is not the one we recorded' do
      fake = FakeStripeClient.new(session: session.merge(metadata: { 'bt_payment_id' => 'someone-else' }))
      adapter = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake })

      expect(adapter.process_event(event:, context:).status).to eq(:ignored)
      expect(payment.reload.status).to eq('pending')
    end

    it 'waits for Pay to mirror the charge on the first tries' do
      event.update!(attempt_count: 0)

      expect(run).to have_attributes(status: :retry, retry_reason: 'pay_charge_missing')
      expect(payment.reload.status).to eq('pending')
    end

    it 'waits when the payment is not saved yet but the event is for one of ours' do
      payment_id = payment.id
      payment.update!(processor_session_reference: 'cs_other')

      expect(run).to have_attributes(status: :retry, retry_reason: 'payment_not_recorded')
      expect(payment_id).to be_present
    end

    it 'ignores a session that carries none of our ids' do
      event.update!(payload: { 'id' => 'evt_1', 'data' => { 'object' => { 'id' => 'cs_1', 'metadata' => {} } } })
      payment.update!(processor_session_reference: 'cs_other')

      expect(run.status).to eq(:ignored)
    end

    it 'waits for Pay to mirror a subscription before binding it to the order' do
      fake = FakeStripeClient.new(session: session.merge(mode: 'subscription', subscription: 'sub_1'))
      adapter = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake })

      expect(adapter.process_event(event:, context:)).to have_attributes(status: :retry, retry_reason: 'pay_subscription_missing')
    end
  end

  describe 'a session that expired' do
    let(:event_type) { 'stripe.checkout.session.expired' }

    it 'fails the payment as expired and leaves the order open to pay again' do
      expect(run).to have_attributes(status: :processed, outcome_kind: :payment_expired)
      expect(payment.reload).to have_attributes(status: 'failed', failure_code: 'expired')
      expect(order.reload).to be_open
    end
  end

  describe 'an asynchronous payment that failed' do
    let(:event_type) { 'stripe.checkout.session.async_payment_failed' }

    it 'fails the payment and raises an alert' do
      expect(run).to have_attributes(status: :alerted, outcome_kind: :payment_failed)
      expect(payment.reload).to have_attributes(status: 'failed', failure_code: 'declined')
    end
  end

  describe 'a failed payment intent' do
    let(:event_type) { 'stripe.payment_intent.payment_failed' }
    let(:object) { { 'id' => 'pi_1', 'object' => 'payment_intent' } }
    let(:fake) { FakeStripeClient.new(session:, intent: { id: 'pi_1', metadata: { 'bt_payment_id' => payment.id.to_s } }) }

    it 'fails the payment' do
      expect(run).to have_attributes(status: :alerted, outcome_kind: :payment_failed)
      expect(payment.reload.status).to eq('failed')
    end

    it 'does nothing when Stripe says the intent succeeded after all' do
      fake = FakeStripeClient.new(intent: { id: 'pi_1', status: 'succeeded' })
      adapter = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake })

      expect(adapter.process_event(event:, context:).status).to eq(:ignored)
    end
  end

  it 'ignores an event type it does not handle' do
    event.update!(event_type: 'stripe.customer.created')

    expect(run.status).to eq(:ignored)
  end

  it 'asks core to retry when Stripe cannot be reached' do
    allow(fake.checkout.sessions).to receive(:retrieve).and_raise(Stripe::APIConnectionError.new('down'))

    expect(run).to have_attributes(status: :retry, retry_reason: 'stripe_unavailable')
  end
end
