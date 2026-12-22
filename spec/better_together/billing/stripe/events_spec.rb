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

  let(:pay_customer) { Pay::Customer.create!(owner: buyer, platform: host_platform, processor: 'stripe', processor_id: 'cus_1') }

  before { BetterTogether::Billing.register_processor(:stripe, -> { stripe_adapter }) }

  def run = stripe_adapter.process_event(event:, context:)

  describe 'a completed session' do
    let(:attempts) { described_class::PAY_SYNC_ATTEMPTS }

    it 'settles the payment from what Stripe says, with the charge as its reference' do
      result = run

      expect(result).to have_attributes(status: :processed, outcome_kind: :payment_succeeded, subject: payment.order)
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

    context 'when the payment moved on to a newer session' do
      before { payment.update!(processor_session_reference: 'cs_newer') }

      it 'ignores the expiry of the replaced session without retrying' do
        event.update!(event_type: 'stripe.checkout.session.expired')

        expect(run).to have_attributes(status: :ignored)
        expect(payment.reload.status).to eq('pending')
      end

      it 'ignores the failure of the replaced session without retrying' do
        event.update!(event_type: 'stripe.checkout.session.async_payment_failed')

        expect(run).to have_attributes(status: :ignored)
      end

      it 'keeps a paid replaced session a retry so the money is not dropped' do
        expect(run).to have_attributes(status: :retry, retry_reason: 'payment_not_recorded')
      end
    end

    it 'ignores a session that carries none of our ids' do
      event.update!(payload: { 'id' => 'evt_1', 'data' => { 'object' => { 'id' => 'cs_1', 'metadata' => {} } } })
      payment.update!(processor_session_reference: 'cs_other')

      expect(run.status).to eq(:ignored)
    end

    it 'links the Pay charge once Pay has mirrored it, without waiting' do
      event.update!(attempt_count: 0)
      charge = Pay::Charge.create!(customer: pay_customer, processor_id: 'ch_1', amount: 4500)

      expect(run.status).to eq(:processed)
      expect(payment.reload.pay_charge).to eq(charge)
    end

    it 'does not link a Pay charge that belongs to another platform' do
      other = create(:better_together_platform)
      stranger = Pay::Customer.create!(owner: create(:better_together_person), platform: other, processor: 'stripe', processor_id: 'cus_2')
      Pay::Charge.create!(customer: stranger, processor_id: 'ch_1', amount: 4500)

      expect(run.status).to eq(:processed)
      expect(payment.reload.pay_charge).to be_nil
    end

    it 'binds a mirrored subscription to the order that bought it' do
      subscription = Pay::Subscription.create!(customer: pay_customer, name: 'default', processor_id: 'sub_1', processor_plan: 'price_1',
                                               status: 'active')
      allow(BetterTogether::Billing::Subscriptions::Adopt).to receive(:call)
      fake = FakeStripeClient.new(session: session.merge(mode: 'subscription', subscription: 'sub_1', payment_intent: nil))
      adapter = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake })

      expect(adapter.process_event(event:, context:)).to have_attributes(status: :processed, outcome_kind: :subscription_started)
      expect(BetterTogether::Billing::Subscriptions::Adopt).to have_received(:call).with(pay_subscription: subscription,
                                                                                         order: payment.order)
    end

    it 'alerts the operators when core refuses to adopt the subscription' do
      Pay::Subscription.create!(customer: pay_customer, name: 'default', processor_id: 'sub_1', processor_plan: 'price_1', status: 'active')
      allow(BetterTogether::Billing::Subscriptions::Adopt).to receive(:call).and_raise(
        BetterTogether::Billing::Subscriptions::Adopt::Refused, 'no'
      )
      fake = FakeStripeClient.new(session: session.merge(mode: 'subscription', subscription: 'sub_1', payment_intent: nil))
      adapter = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake })

      expect(adapter.process_event(event:, context:)).to have_attributes(status: :alerted, message: 'no')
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

    # The buyer pressed "Pay" again: the earlier session is expired while the new one is being saved.
    it 'leaves a payment alone when a newer session replaced this one while it waited for the lock', :aggregate_failures do
      allow(payment).to receive(:with_lock).and_wrap_original do |lock, &block|
        BetterTogether::Billing::Payment.where(id: payment.id).update_all(processor_session_reference: 'cs_2') # rubocop:disable Rails/SkipsModelValidations
        lock.call(&block)
      end
      allow_any_instance_of(described_class).to receive(:payment_for_session).and_return(payment) # rubocop:disable RSpec/AnyInstance

      expect(run.status).not_to eq(:processed)
      expect(payment.reload).to have_attributes(status: payment.status, failure_code: nil)
      expect(payment.status).not_to eq('failed')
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
