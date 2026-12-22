# frozen_string_literal: true

require 'rails_helper'

RSpec.describe BetterTogether::Billing::Stripe::Adapter do
  let(:adapter) { described_class.new }
  let(:vendor_event) do
    Stripe::Event.construct_from(
      id: 'evt_1', object: 'event', type: 'charge.refunded', created: 1_700_000_000, livemode: false,
      api_version: BetterTogether::Billing::Stripe::API_VERSION,
      data: { object: { id: 'ch_1', object: 'charge', status: 'succeeded', billing_details: { email: 'a@b.c' } } }
    )
  end

  it_behaves_like 'a conforming processor adapter'
  it_behaves_like 'an adapter that ingests webhooks'

  it 'subscribes to the payment events it handles and tells core which platform and customer an event is for' do
    expect(adapter.webhook_event_types).to include('stripe.checkout.session.completed', 'stripe.payment_intent.payment_failed')
    event = Stripe::Event.construct_from(
      id: 'evt_2', object: 'event', type: 'checkout.session.completed', created: 1_700_000_000, livemode: false,
      data: { object: { id: 'cs_1', object: 'checkout.session', customer: 'cus_1', metadata: { bt_platform_id: 'plat-1' } } }
    )

    expect(adapter.normalize_webhook(event)).to include(platform_id: 'plat-1', customer_ref: 'cus_1')
  end

  it 'is registered with core under the name stripe' do
    BetterTogether::Billing::Stripe.register!

    expect(BetterTogether::Billing.processor_names).to include(:stripe)
    expect(BetterTogether::Billing.processor_adapter(:stripe)).to be_a(described_class)
  end

  it 'keeps no personal data in a sanitized payload' do
    payload = adapter.normalize_webhook(vendor_event)[:payload]

    expect(adapter.sanitize_payload(payload).to_s).not_to include('a@b.c')
  end

  describe 'catalog and lookups' do
    let(:fake) { FakeStripeClient.new }
    let(:adapter) { described_class.new(client_factory: ->(_context, **) { fake }) }
    let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: BetterTogether::Platform.new, processor: :stripe) }

    it 'advertises checkout, catalog sync and lookups and the kinds it can look up' do
      expect(adapter.capabilities).to contain_exactly(:checkout, :portal, :catalog_sync, :lookups, :refunds, :subscription_tax,
                                                      :subscription_price_change)
      expect(adapter.lookup_kinds).to eq(%i[products prices])
    end

    it 'turns a Stripe failure into a LookupError with a message that is safe to show' do
      allow(fake.products).to receive(:list).and_raise(Stripe::APIConnectionError.new('sk_live_secret leaked in vendor text'))

      expect { adapter.lookup(context:, kind: :products) }
        .to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError, /unavailable/)
    end

    it 'says so plainly when no key is configured' do
      adapter = described_class.new(client_factory: lambda { |_context, **|
        raise BetterTogether::Billing::Stripe::Client::NotConfigured, 'Stripe is not configured for this platform'
      })

      expect { adapter.lookup(context:, kind: :products) }
        .to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError, /not configured/)
    end
  end

  it 'ignores an event it does not handle yet' do
    event = instance_double(BetterTogether::Billing::Event, event_type: 'stripe.charge.refunded')

    expect(adapter.process_event(event:, context: nil).status).to eq(:ignored)
  end
end
