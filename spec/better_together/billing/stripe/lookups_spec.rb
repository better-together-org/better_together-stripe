# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

RSpec.describe BetterTogether::Billing::Stripe::Lookups do
  let(:products) do
    [Stripe::Product.construct_from(id: 'prod_1', name: 'Member', active: true),
     Stripe::Product.construct_from(id: 'prod_2', name: 'Patron', active: true)]
  end
  let(:prices) do
    [Stripe::Price.construct_from(id: 'price_1', currency: 'cad', unit_amount: 4500, recurring: { interval: 'month' }),
     Stripe::Price.construct_from(id: 'price_2', currency: 'cad', unit_amount: 1000, recurring: nil)]
  end
  let(:client) { FakeStripeClient.new(product_list: products, price_list: prices) }
  let(:lookups) { described_class.new(client) }

  it 'lists products as readable options and filters by what the steward typed' do
    options = lookups.call(kind: :products, search: 'pat')

    expect(options.map(&:to_select_option)).to eq([{ value: 'prod_2', text: 'Patron (prod_2)' }])
  end

  it 'lists the prices of a product with amount, currency and interval' do
    texts = lookups.call(kind: :prices, scope: { product: 'prod_1' }).map(&:text)

    expect(texts).to eq(['CAD 45.00 / month (price_1)', 'CAD 10.00 (price_2)'])
    expect(client.prices.calls.last[:params]).to include(product: 'prod_1', active: true)
  end

  it 'refuses a kind it does not serve' do
    expect { lookups.call(kind: :currencies) }.to raise_error(ArgumentError)
  end
end
