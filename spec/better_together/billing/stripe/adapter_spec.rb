# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BetterTogether::Billing::Stripe::Adapter do
  let(:adapter) { described_class.new }
  let(:vendor_event) do
    ::Stripe::Event.construct_from(
      id: 'evt_1', object: 'event', type: 'charge.refunded', created: 1_700_000_000, livemode: false,
      api_version: BetterTogether::Billing::Stripe::API_VERSION,
      data: { object: { id: 'ch_1', object: 'charge', status: 'succeeded', billing_details: { email: 'a@b.c' } } }
    )
  end

  it_behaves_like 'a conforming processor adapter'
  it_behaves_like 'an adapter that ingests webhooks'

  it 'is registered with core under the name stripe' do
    BetterTogether::Billing::Stripe.register!

    expect(BetterTogether::Billing.processor_names).to include(:stripe)
    expect(BetterTogether::Billing.processor_adapter(:stripe)).to be_a(described_class)
  end

  it 'keeps no personal data in a sanitized payload' do
    payload = adapter.normalize_webhook(vendor_event)[:payload]

    expect(adapter.sanitize_payload(payload).to_s).not_to include('a@b.c')
  end

  it 'ignores an event it does not handle yet' do
    event = instance_double(BetterTogether::Billing::Event, event_type: 'stripe.charge.refunded')

    expect(adapter.process_event(event:, context: nil).status).to eq(:ignored)
  end
end
