# frozen_string_literal: true

# A plan sold through Stripe, for any spec that registers this gem's adapter.
module StripeJourneyHelpers
  # A plan sold through Stripe. With `sync: true` core's own sync job runs inline and pushes it to the Stripe test account.
  def create_stripe_plan(name:, amount_cents:, currency: 'CAD', interval: 'month', sync: false)
    attributes = { processor: 'stripe', name:, listed: true, amount_cents:, currency:, billing_interval: interval,
                   accepted_payment_methods: [] }
    return create(:better_together_billing_plan, :unlinked, **attributes) unless sync

    previous = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :inline
    begin
      BetterTogether::Billing::Plan.create!(platform: host_platform, identifier: "stripe-#{SecureRandom.hex(4)}", description: name,
                                            **attributes.except(:accepted_payment_methods, :listed), manages_processor_product: true,
                                            sync_status: 'pending', active: true).reload.tap { |plan| plan.update!(listed: true) }
    ensure
      ActiveJob::Base.queue_adapter = previous
    end
  end
end

# Shared setup for browser journeys that sell through Stripe: Community Engine's fully configured billing platform
# (Canadian geography, tax, agreements, a buyer and a steward) plus this gem's adapter registered, and plans that exist on Stripe.
RSpec.shared_context 'with stripe as a payment method' do
  include_context 'with a fully configured billing platform'

  let(:stripe_adapter) { BetterTogether::Billing::Stripe::Adapter.new }

  before do
    BetterTogether::Billing.register_processor(:stripe, -> { stripe_adapter })
  end

  include StripeJourneyHelpers
end
