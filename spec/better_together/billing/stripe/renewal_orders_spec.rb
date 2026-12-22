# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

# A paid renewal invoice is money core has to record, with the tax Stripe charged.
RSpec.describe 'Stripe renewal invoices recorded as orders' do # rubocop:disable RSpec/DescribeClass
  include_context 'with orders fixtures'

  let(:fake) do
    FakeStripeClient.new(
      subscription: { id: 'sub_1' },
      tax_rate_list: [{ id: 'txr_gst', percentage: 5.0, inclusive: false, metadata: { bt_tax_rate_id: 'rate-gst' } }],
      invoice: { id: 'in_1', status: 'paid', amount_paid: 1050,
                 lines: { data: [{ pricing: { price_details: { price: 'price_1' } } }] },
                 total_taxes: [{ amount: 50, tax_rate_details: { tax_rate: 'txr_gst' } }] },
      invoice_payments: [{ payment: { type: 'charge', charge: 'ch_9' } }]
    )
  end
  let(:adapter) { BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake }) }
  let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: host_platform, processor: :stripe) }
  let(:customer) { Pay::Customer.create!(owner: buyer, platform: host_platform, processor: 'stripe', processor_id: 'cus_1') }
  let!(:pay_subscription) do
    Pay::Stripe::Subscription.create!(customer:, name: 'default', processor_id: 'sub_1', processor_plan: 'price_1', status: 'active')
  end
  let(:term) { instance_double(BetterTogether::Billing::SubscriptionTerm) }
  let(:event) do
    create(:better_together_billing_event, processor: 'stripe', event_type: 'stripe.invoice.paid', attempt_count: 5,
                                           payload: { 'id' => 'evt_1', 'data' => { 'object' => {
                                             'id' => 'in_1', 'subscription' => 'sub_1', 'billing_reason' => 'subscription_cycle'
                                           } } })
  end

  before do
    BetterTogether::Billing.register_processor(:stripe, -> { adapter })
    allow(BetterTogether::Billing::SubscriptionTerm).to receive(:find_by)
      .with(platform_id: host_platform.id, pay_subscription_id: pay_subscription.id).and_return(term)
    allow(BetterTogether::Billing::Subscriptions::RecordRenewal).to receive(:call)
  end

  it 'hands core the invoice, the amount paid, the tax by rate and the charge' do
    adapter.process_event(event:, context:)

    expect(BetterTogether::Billing::Subscriptions::RecordRenewal).to have_received(:call)
      .with(term:, reference: 'in_1', amount_cents: 1050, charge_reference: 'ch_9', pay_charge: nil,
            price_references: ['price_1'],
            taxes: [BetterTogether::Billing::ChargedTax.new(rate_ref: 'rate-gst', amount_cents: 50)])
  end
end
