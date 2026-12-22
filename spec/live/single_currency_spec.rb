# frozen_string_literal: true

require 'rails_helper'

# Adaptive Pricing would let a buyer abroad pay a converted amount that core never worked out. Stripe's test mode plays a
# buyer in France for an email holding +location_FR. Run with:
#   bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live/single_currency_spec.rb'
RSpec.describe 'The currency a Stripe buyer is offered', :js, :no_auth, :skip_host_setup, :stripe_live, retry: 0, type: :feature do
  include_context 'with a live stripe buyer'

  let(:abroad) { StripeLive.client.v1.customers.create({ email: "dev-buyer+location_FR#{SecureRandom.hex(3)}@example.test" }) }

  def expect_no_converted_price
    expect(page).to have_current_path(/checkout\.stripe\.com/, url: true, wait: 60)
    expect(page).to have_text('10.00', wait: 30)
    sleep 3 # the currency choice is drawn after the amounts
    live_shot('single_currency_abroad')
    expect(page).to have_no_text('€')
  end

  def expect_only(session_id, mode:, total_cents:)
    session = StripeLive.client.v1.checkout.sessions.retrieve(session_id)

    expect(session).to have_attributes(mode:, currency: 'cad', amount_total: total_cents)
    expect(session.adaptive_pricing.enabled).to be(false)
  end

  it 'offers a subscription only in the order currency, at the order total' do
    order = go_to_stripe(stripe_customer: abroad.id)
    expect_no_converted_price

    order.reload
    expect_only(order.payments.where(processor: 'stripe').last.processor_session_reference, mode: 'subscription',
                                                                                            total_cents: order.total_cents)
  end

  # A one-time purchase, made through the gem's own Checkout with an inline line.
  it 'offers a one-time payment only in the order currency' do
    session = one_time_session
    # Not visit: it waits for a load event Stripe's page does not reliably fire.
    page.execute_script('window.location.assign(arguments[0])', session.url)
    expect_no_converted_price

    expect_only(session.reference, mode: 'payment', total_cents: 1000)
  end

  def one_time_session
    customers = instance_double(BetterTogether::Billing::Stripe::Customers, stripe_id: abroad.id)
    price = BetterTogether::Billing::InlinePrice.new(amount_cents: 1000, currency: 'CAD', interval: 'one_time', interval_count: 1,
                                                     name: 'Day pass', description: nil)
    BetterTogether::Billing::Stripe::Checkout.new(StripeLive.client, customers:).create(
      context: nil, order: Struct.new(:id, :expires_at).new(SecureRandom.uuid, nil), payment: Struct.new(:currency).new('CAD'),
      success_url: 'http://www.example.com/', cancel_url: 'http://www.example.com/', idempotency_key: SecureRandom.uuid,
      metadata: {}, tax_cents: 0, mode: :payment,
      lines: [BetterTogether::Billing::CheckoutLine.new(ref: 'l1', quantity: 1, price_data: price)]
    )
  end
end
