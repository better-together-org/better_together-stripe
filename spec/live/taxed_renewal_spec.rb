# frozen_string_literal: true

require 'rails_helper'

# Renewals on a Stripe test clock: tax billed as tax, each paid invoice recorded as an order, a subscription that carries
# no tax flagged and then put right from its next invoice, and a changed rate applying from the next invoice only.
# Run with: bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live/taxed_renewal_spec.rb'
RSpec.describe 'Tax on Stripe renewals', :js, :no_auth, :skip_host_setup, :stripe_live, retry: 0, type: :feature do
  include_context 'with a live stripe buyer'

  let(:stripe) { StripeLive.client }
  let(:clock) { stripe.v1.test_helpers.test_clocks.create({ frozen_time: Time.zone.now.to_i, name: "tax #{SecureRandom.hex(3)}" }) }
  let(:customer) { stripe.v1.customers.create({ test_clock: clock.id, email: 'dev-buyer@example.test', name: 'Dev Buyer' }) }
  let(:qst) { host_platform.billing_tax_rates.find_by!(rate: BigDecimal('0.09975')) }

  after { stripe.v1.test_helpers.test_clocks.delete(clock.id) }

  def subscribe
    order = go_to_stripe(stripe_customer: customer.id, state: 'Quebec')
    pay_on_hosted_checkout(email: nil, shot: false)
    expect(page).to have_current_path(%r{/billing/orders/#{order.id}}, wait: 90)
    deliver_stripe_events
    wait_for_status(order, 'paid')
    BetterTogether::Billing::Order.find(order.id)
  end

  def clock_ready? = stripe.v1.test_helpers.test_clocks.retrieve(clock.id).status == 'ready'

  def advance_clock(days)
    stripe.v1.test_helpers.test_clocks.advance(clock.id, { frozen_time: days.days.from_now.to_i })
    90.times { clock_ready? ? break : sleep(2) }
  end

  def renew(days)
    advance_clock(days)
    deliver_stripe_events(types: %w[invoice.])
  end

  def renewals(first) = host_platform.billing_orders.where(subject: first.reload.subject).where.not(id: first.id).order(:created_at)

  def sync(apply:) = BetterTogether::Billing::Subscriptions::SyncTaxes.call(platform: host_platform, apply:).map(&:changed)

  it 'records each renewal with the tax Stripe billed, through a backfill and a rate change', :aggregate_failures do
    first = subscribe
    expect(first).to have_attributes(total_cents: 1150, tax_cents: 150, review_reason: nil)

    # As a subscription made before tax was billed as tax: nothing on it.
    subscription_id = first.pay_subscription.processor_id
    item = stripe.v1.subscriptions.retrieve(subscription_id).items.data.first
    stripe.v1.subscriptions.update(subscription_id, { items: [{ id: item.id, tax_rates: '' }], proration_behavior: 'none' })
    renew(32)
    expect(renewals(first).map { |order| [order.total_cents, order.tax_cents, order.review_reason, order.status] })
      .to eq([[1000, 0, 'charge_mismatch', 'paid']])

    expect(sync(apply: false)).to eq([true])
    expect(stripe.v1.subscriptions.retrieve(subscription_id).items.data.first.tax_rates).to be_empty
    expect(sync(apply: true)).to eq([true])
    expect(sync(apply: true)).to eq([false])
    renew(63)
    expect(renewals(first).last).to have_attributes(total_cents: 1150, tax_cents: 150, review_reason: nil, status: 'paid')

    qst.update!(rate: 0.12)
    expect(sync(apply: true)).to eq([true])
    renew(94)
    latest = renewals(first).last
    expect(latest).to have_attributes(total_cents: 1170, tax_cents: 170, review_reason: nil)
    expect(latest.tax_lines.map(&:amount_cents)).to contain_exactly(50, 120)
    expect(renewals(first).size).to eq(3)
    expect(renewals(first).first.tax_cents).to eq(0)

    payment = latest.payments.sole
    perform_enqueued_jobs do
      BetterTogether::Billing::Refunds::Issue.call(payment:, amount_cents: payment.amount_cents, idempotency_key: "live-#{payment.id}")
    end
    expect(stripe.v1.refunds.list({ charge: payment.processor_reference }).data.sum(&:amount)).to eq(1170)
  end
end
