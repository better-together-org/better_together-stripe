# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

# Stripe renews a subscription by itself, so a renewal arrives as an invoice event and core's state stays Pay's.
RSpec.describe 'Stripe renewal invoices' do # rubocop:disable RSpec/DescribeClass
  include_context 'with orders fixtures'

  let(:renewed_end) { 1_705_270_400 }
  let(:fake) do
    FakeStripeClient.new(subscription: { id: 'sub_1', status: stripe_status,
                                         items: { object: 'list', has_more: false, data: [{ price: { id: 'price_1' }, quantity: 1,
                                                                                            current_period_start: 1_702_592_000,
                                                                                            current_period_end: renewed_end }] } })
  end
  let(:stripe_status) { 'active' }
  let(:adapter) { BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake }) }
  let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: host_platform, processor: :stripe) }
  let(:pay_customer) { Pay::Customer.create!(owner: buyer, platform: host_platform, processor: 'stripe', processor_id: 'cus_1') }
  let!(:pay_subscription) do
    Pay::Stripe::Subscription.create!(customer: pay_customer, name: 'default', processor_id: 'sub_1', processor_plan: 'price_1',
                                      status: 'active',
                                      current_period_end: Time.zone.at(1_702_592_000))
  end
  let(:event_type) { 'stripe.invoice.paid' }
  let(:object) { { 'id' => 'in_1', 'object' => 'invoice', 'subscription' => 'sub_1', 'billing_reason' => 'subscription_cycle' } }
  let(:attempts) { 0 }
  let(:event) do
    create(:better_together_billing_event, processor: 'stripe', event_type:, attempt_count: attempts,
                                           payload: { 'id' => 'evt_1', 'type' => event_type.delete_prefix('stripe.'),
                                                      'data' => { 'object' => object } })
  end

  before do
    BetterTogether::Billing.register_processor(:stripe, -> { adapter })
    Current.platform = host_platform
  end

  after { Current.platform = nil }

  def run = adapter.process_event(event:, context:)

  it 'is one of the events the adapter asks Pay to deliver' do
    expect(adapter.webhook_event_types).to include('stripe.invoice.paid', 'stripe.invoice.payment_failed')
  end

  describe 'a paid renewal' do
    it 'brings Pay up to the new period from what Stripe says and recomputes access' do
      expect { run }.to have_enqueued_job(BetterTogether::Billing::SyncEntitlementJob).with(pay_subscription.id).at_least(:once)
      expect(run).to have_attributes(status: :processed, outcome_kind: :subscription_renewing)
      expect(pay_subscription.reload.current_period_end).to eq(Time.zone.at(renewed_end))
    end

    it 'finds the subscription under the invoice parent in newer API versions' do
      object.delete('subscription')
      object['parent'] = { 'subscription_details' => { 'subscription' => 'sub_1' } }

      expect(run).to have_attributes(status: :processed, outcome_kind: :subscription_renewing)
    end

    it 'leaves the first invoice to its Checkout session' do
      object['billing_reason'] = 'subscription_create'

      expect(run).to have_attributes(status: :ignored)
      expect(fake.subscriptions.calls).to be_empty
    end

    it 'ignores an invoice that is not for a subscription' do
      object.delete('subscription')

      expect(run).to have_attributes(status: :ignored)
    end
  end

  describe 'a failed renewal' do
    let(:event_type) { 'stripe.invoice.payment_failed' }
    let(:stripe_status) { 'past_due' }

    it 'alerts the operators and moves Pay to past due so the grace period can start' do
      expect { run }.to have_enqueued_job(BetterTogether::Billing::SyncEntitlementJob).with(pay_subscription.id).at_least(:once)
      expect(run).to have_attributes(status: :alerted, outcome_kind: :subscription_past_due)
      expect(pay_subscription.reload.status).to eq('past_due')
    end
  end

  describe 'a subscription Pay has not mirrored yet' do
    before { pay_subscription.delete }

    it 'asks to be retried, then gives up because it is not ours' do
      expect(run).to have_attributes(status: :retry, retry_reason: 'pay_subscription_missing')
      stale = create(:better_together_billing_event, processor: 'stripe', event_type:, attempt_count: BetterTogether::Billing::Stripe::Events::PAY_SYNC_ATTEMPTS,
                                                     payload: event.payload)
      expect(adapter.process_event(event: stale, context:)).to have_attributes(status: :ignored)
    end
  end

  it 'never touches another platform\'s subscription' do
    other = create(:better_together_platform)
    stranger = Pay::Customer.create!(owner: create(:better_together_person), platform: other, processor: 'stripe', processor_id: 'cus_2')
    foreign = Pay::Subscription.create!(customer: stranger, name: 'default', processor_id: 'sub_9', processor_plan: 'price_1',
                                        status: 'active')
    object['subscription'] = 'sub_9'

    expect(run).to have_attributes(status: :retry)
    expect(foreign.reload.status).to eq('active')
    expect(pay_subscription.reload.current_period_end).to eq(Time.zone.at(1_702_592_000))
  end
end
