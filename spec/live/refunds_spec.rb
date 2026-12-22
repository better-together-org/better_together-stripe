# frozen_string_literal: true

require 'rails_helper'

# Money going back, from either side: a steward refunds in core, or someone refunds in the Stripe Dashboard. Either way the
# events Stripe really produced must leave one refund in core and Pay's mirror of the charge agreeing with it.
# Run with: bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live/refunds_spec.rb'
RSpec.describe 'Refunding a Stripe payment', :js, :no_auth, :skip_host_setup, :stripe_live, retry: 0, type: :feature do
  include_context 'with a live stripe buyer'

  def paid_payment
    order = go_to_stripe
    pay_on_hosted_checkout(shot: false)
    expect(page).to have_current_path(%r{/billing/orders/#{order.id}}, wait: 90)
    deliver_stripe_events
    wait_for_status(order, 'paid')
    BetterTogether::Billing::Order.find(order.id).payments.where(processor: 'stripe').succeeded.last
  end

  def deliver_refund_events
    wait_for_stripe_event('charge.refunded')
    deliver_stripe_events(types: %w[refund. charge.refunded])
  end

  def expect_one_settled_refund(payment, cents) # rubocop:disable Metrics/AbcSize
    expect(payment.reload.refunds.map { |r| [r.status, r.amount_cents] }).to eq([['succeeded', cents]])
    expect(payment.status).to eq('partially_refunded')
    expect(Pay::Charge.find_by!(processor_id: payment.processor_reference).amount_refunded).to eq(cents)
  end

  it 'settles a refund a steward starts, once', :aggregate_failures do
    payment = paid_payment

    perform_enqueued_jobs do
      BetterTogether::Billing::Refunds::Issue.call(payment:, amount_cents: 400, idempotency_key: "live-#{SecureRandom.uuid}")
    end
    expect(payment.refunds.sole.processor_reference).to start_with('re_')
    deliver_refund_events

    expect_one_settled_refund(payment, 400)
  end

  it 'records a refund made in the Stripe Dashboard', :aggregate_failures do
    payment = paid_payment

    StripeLive.client.v1.refunds.create({ charge: payment.processor_reference, amount: 300 })
    deliver_refund_events

    expect_one_settled_refund(payment, 300)
  end
end
