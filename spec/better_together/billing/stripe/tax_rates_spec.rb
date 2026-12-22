# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

# Tax is billed as Stripe tax rates, so a subscription's renewals carry it too.
RSpec.describe 'Stripe tax rates' do # rubocop:disable RSpec/DescribeClass
  include_context 'with orders fixtures'

  let(:gst) { component('rate-gst', 'GST', '0.05') }
  let(:qst) { component('rate-qst', 'QST', '0.09975', region_code: 'QC') }
  let(:existing) do
    { id: 'txr_gst', percentage: 5.0, inclusive: false, active: true, metadata: { bt_tax_rate_id: 'rate-gst' } }
  end
  let(:fake) { FakeStripeClient.new(tax_rate_list: [existing]) }
  let(:rates) { BetterTogether::Billing::Stripe::TaxRates.new(fake) }

  def component(ref, label, rate, inclusive: false, region_code: nil)
    BetterTogether::Billing::TaxComponent.new(ref:, label:, rate: BigDecimal(rate), inclusive:, country_iso: 'CA', region_code:,
                                              registration_number: nil)
  end

  def created = fake.tax_rates.calls.select { |call| call[:verb] == :create }.pluck(:params)

  it 'reuses the tax rate already made for a CE rate and creates only the missing one', :aggregate_failures do
    expect(rates.ids_for([gst, qst]).first).to eq('txr_gst')
    expect(created.sole).to include(display_name: 'QST', percentage: '9.975', inclusive: false, country: 'CA', state: 'QC',
                                    metadata: { bt_tax_rate_id: 'rate-qst' })
  end

  it 'makes a new one when the rate or its inclusiveness changes, never editing the old', :aggregate_failures do
    rates.ids_for([component('rate-gst', 'GST', '0.06')])
    rates.ids_for([component('rate-gst', 'GST', '0.05', inclusive: true)])

    expect(created.map { |params| params.values_at(:percentage, :inclusive) }).to eq([['6.0', false], ['5.0', true]])
    expect(fake.tax_rates.calls.pluck(:verb)).not_to include(:update)
  end

  describe 'on a checkout line' do
    let(:line) do
      BetterTogether::Billing::CheckoutLine.new(ref: 'l1', quantity: 1, processor_price_id: 'price_1', recurring: true,
                                                taxes: [gst, qst])
    end
    let(:params) do
      checkout = BetterTogether::Billing::Stripe::Checkout.new(fake, customers: instance_double(
        BetterTogether::Billing::Stripe::Customers, stripe_id: 'cus_1'
      ))
      checkout.create(context: nil, order: instance_double(BetterTogether::Billing::Order, id: 'o1', expires_at: nil),
                      payment: instance_double(BetterTogether::Billing::Payment, currency: 'CAD'), success_url: 'https://x.test/s',
                      cancel_url: 'https://x.test/c', idempotency_key: 'k', metadata: {}, tax_cents: 449, mode: :subscription,
                      lines: [line])
      fake.checkout.sessions.calls.last[:params]
    end

    it 'bills the taxes as tax on the line, with no tax line', :aggregate_failures do
      expect(params[:line_items].sole).to include(price: 'price_1', tax_rates: ['txr_gst', start_with('taxrate_')])
      expect(params[:metadata]).to include('bt_tax_mode' => 'rates')
    end
  end

  describe 'on a subscription' do
    let(:fake) do
      FakeStripeClient.new(tax_rate_list: [existing], subscription: {
                             default_tax_rates: [], items: { object: 'list', has_more: false, data: [{ id: 'si_1', tax_rates: current }] }
                           })
    end
    let(:current) { [] }

    let(:sync) do
      lambda do |taxes, dry_run: false|
        BetterTogether::Billing::Stripe::SubscriptionTaxes.new(fake).call('sub_1', taxes:, dry_run:, idempotency_key: 'k')
      end
    end

    let(:updates) { -> { fake.subscriptions.calls.select { |call| call[:verb] == :update } } }

    it 'adds the rates to each item without prorating', :aggregate_failures do
      expect(sync.call([gst])).to be(true)
      expect(updates.call.sole[:params]).to include(items: [{ id: 'si_1', tax_rates: ['txr_gst'] }], proration_behavior: 'none')
    end

    it 'only reports the difference on a dry run', :aggregate_failures do
      expect(sync.call([gst, qst], dry_run: true)).to be(true)
      expect(updates.call).to be_empty
      expect(created).to be_empty
    end

    context 'when it already carries them' do
      let(:current) { [existing] }

      it 'changes nothing', :aggregate_failures do
        expect(sync.call([gst])).to be(false)
        expect(updates.call).to be_empty
      end

      it 'clears them when no tax applies any more' do
        sync.call([])

        expect(updates.call.sole[:params][:items]).to eq([{ id: 'si_1', tax_rates: '' }])
      end
    end
  end
end
