# frozen_string_literal: true

require 'rails_helper'

# Where a verified delivery starts: Pay checks the signature in its own controller (core's webhook security spec covers a forged
# or unsigned request for every processor), then hands the Stripe event to whoever subscribed. This follows it from there.
RSpec.describe 'Stripe webhook delivery' do # rubocop:disable RSpec/DescribeClass
  include ActiveJob::TestHelper

  include_context 'with orders fixtures'
  include_context 'with billing switched on'

  let(:vendor_event) do
    Stripe::Event.construct_from(
      id: 'evt_delivery_1', object: 'event', type: 'checkout.session.completed', created: 1_700_000_000, livemode: false,
      data: { object: { id: 'cs_1', object: 'checkout.session', customer: 'cus_unknown', metadata: { bt_payment_id: '1' } } }
    )
  end

  before do
    BetterTogether::Billing.register_processor(:stripe, -> { BetterTogether::Billing::Stripe::Adapter.new })
    BetterTogether::Billing::WebhookSubscriptions.subscribe_all!
  end

  def deliver = Pay::Webhooks.instrument(type: "stripe.#{vendor_event.type}", event: vendor_event)

  it 'logs the event once and queues processing by event id, whatever the number of deliveries' do
    expect { 2.times { deliver } }
      .to change { BetterTogether::Billing::Event.where(processor: 'stripe', event_id: 'evt_delivery_1').count }.by(1)

    expect(enqueued_jobs.pluck('job_class')).to include('BetterTogether::Billing::ProcessBillingEventJob')
  end

  it 'queues nothing with the payload in its arguments' do
    deliver

    expect(enqueued_jobs.to_s).not_to include('cs_1')
  end
end
