# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

RSpec.describe BetterTogether::Billing::Stripe::Catalog do
  let(:client) { FakeStripeClient.new }
  let(:catalog) { described_class.new(client) }
  let(:monthly) do
    BetterTogether::Billing::CatalogPrice.new(ref: 'pr-1', amount_cents: 4500, currency: 'CAD', interval: 'month', interval_count: 1,
                                              active: true, processor_price_id: nil, lookup_key: nil)
  end
  let(:one_time) do
    BetterTogether::Billing::CatalogPrice.new(ref: 'pr-2', amount_cents: 1000, currency: 'CAD', interval: 'one_time', interval_count: 1,
                                              active: true, processor_price_id: nil, lookup_key: nil)
  end
  let(:item) do
    BetterTogether::Billing::CatalogItem.new(ref: 'plan-1', kind: 'plan', name: 'Member', description: 'Monthly membership', active: true,
                                             tax_code: nil, processor_product_id: nil, prices: [monthly, one_time])
  end

  describe '#sync for a new item' do
    subject(:result) { catalog.sync(item:, idempotency_key: 'sync-1') }

    it 'creates the product and one price per price, each under a key derived from the core key' do
      result

      expect(client.products.calls.map { |c| c[:opts][:idempotency_key] }).to eq(['sync-1:product'])
      expect(client.prices.calls.map { |c| c[:opts][:idempotency_key] }).to eq(%w[sync-1:price:pr-1 sync-1:price:pr-2])
    end

    it 'sends lowercase currency, recurring terms only for a recurring price, and core ref in metadata' do
      result
      recurring, single = client.prices.calls.pluck(:params)

      expect(recurring).to include(currency: 'cad', unit_amount: 4500, recurring: { interval: 'month', interval_count: 1 })
      expect(single).not_to have_key(:recurring)
      expect(recurring[:metadata]).to eq('better_together_ref' => 'pr-1')
    end

    it 'returns the product id and a PriceInfo carrying each CatalogPrice ref' do
      expect(result.prices.map(&:ref)).to eq(%w[pr-1 pr-2])
      expect(result.price_for('pr-1')).to have_attributes(amount_cents: 4500, currency: 'CAD', interval: 'month')
      expect(result.price_for('pr-2').interval).to eq('one_time')
      expect(result.product_id).to start_with('product_')
    end
  end

  describe '#sync for an item already on Stripe' do
    let(:owned) { { id: 'prod_9', name: 'Old', metadata: { 'better_together_ref' => 'plan-1' } } }
    let(:client) { FakeStripeClient.new(product: owned) }
    let(:linked) { monthly.with(processor_price_id: 'price_9', ref: 'pr-1') }
    let(:item) { super().with(processor_product_id: 'prod_9', prices: [linked]) }

    it 'updates name, description and active on a product this app created, and only the active flag of a price' do
      catalog.sync(item:, idempotency_key: 'sync-2')

      expect(client.products.calls.pluck(:verb)).to eq(%i[retrieve update])
      expect(client.prices.calls).to contain_exactly(a_hash_including(verb: :update, id: 'price_9', params: { active: true }))
    end

    it 'creates nothing new for a price that already exists' do
      catalog.sync(item:, idempotency_key: 'sync-2')

      expect(client.prices.calls.pluck(:verb)).not_to include(:create)
    end

    context 'when the product was linked by hand' do
      let(:owned) { { id: 'prod_9', name: 'Theirs', metadata: {} } }

      it 'leaves the product alone' do
        catalog.sync(item:, idempotency_key: 'sync-2')

        expect(client.products.calls.pluck(:verb)).to eq([:retrieve])
      end
    end
  end

  describe '#price and #product' do
    it 'returns nil when Stripe says the object does not exist' do
      missing = Stripe::InvalidRequestError.new('No such price', 'id', http_status: 404, code: 'resource_missing')
      allow(client.prices).to receive(:retrieve).and_raise(missing)

      expect(catalog.price('price_gone')).to be_nil
    end

    it 'describes a price' do
      allow(client.prices).to receive(:retrieve).and_return(
        Stripe::Price.construct_from(id: 'price_1', product: 'prod_1', unit_amount: 900, currency: 'cad', active: true,
                                     recurring: { interval: 'year', interval_count: 1, usage_type: 'licensed' }, metadata: {})
      )

      expect(catalog.price('price_1')).to have_attributes(price_id: 'price_1', amount_cents: 900, currency: 'CAD', interval: 'year')
    end
  end
end
