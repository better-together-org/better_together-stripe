# frozen_string_literal: true

require 'rails_helper'

# Core works out the tax and the gem bills it as Stripe tax rates, so Stripe's total and tax must match the order's,
# whether the tax is added to the price or already inside it.
# Run with: bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live/tax_total_spec.rb'
RSpec.describe 'Tax on a Stripe order', :js, :no_auth, :skip_host_setup, :stripe_live, retry: 0, type: :feature do
  include_context 'with a live stripe buyer'

  def stripe_session(order)
    reference = order.payments.where(processor: 'stripe').last.processor_session_reference
    StripeLive.client.v1.checkout.sessions.retrieve(reference, { expand: ['line_items'] })
  end

  def expect_session_to_match(order)
    session = stripe_session(order)
    expect([session.amount_total, session.total_details.amount_tax]).to eq([order.total_cents, order.tax_cents])
    expect(session.line_items.data.size).to eq(1)
  end

  def buy_on_stripe
    order = go_to_stripe(state: 'Quebec').reload
    expect(order.tax_cents).to be_positive
    expect_session_to_match(order)
    pay_on_hosted_checkout(shot: false)
    expect(page).to have_current_path(%r{/billing/orders/#{order.id}}, wait: 90)
    deliver_stripe_events
    wait_for_status(order, 'paid')
    order.reload
  end

  it 'charges the order total with each tax added as tax' do
    expect(buy_on_stripe).to have_attributes(review_reason: nil)
  end

  it 'charges the listed price when the price includes the tax' do
    host_platform.billing_tax_registrations.find_each { |registration| registration.update!(prices_include_tax: true) }

    expect(buy_on_stripe).to have_attributes(review_reason: nil)
  end
end
