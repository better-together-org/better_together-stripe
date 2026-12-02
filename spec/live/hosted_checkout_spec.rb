# frozen_string_literal: true

require 'rails_helper'

# A real browser pays on Stripe's hosted page in a Stripe TEST account. Run with:
#   bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live/hosted_checkout_spec.rb'
RSpec.describe 'Paying on Stripe hosted Checkout', :js, :no_auth, :skip_host_setup, :stripe_live, retry: 0, type: :feature do
  include_context 'with a live stripe buyer'

  it 'takes a buyer to Stripe, pays by card, and comes back to a paid order' do
    order = go_to_stripe
    pay_on_hosted_checkout(card: :ok)
    expect(page).to have_current_path(%r{/billing/orders/#{order.id}}, wait: 90)
    # As in core's journeys, jobs run inline only while the action that queues them runs, so Pay's job, core's event job and
    # the entitlement sync all complete, and setup notifications queued earlier are left alone.
    deliver_stripe_events
    wait_for_status(order, 'paid')
    page.refresh
    expect(page).to have_css("##{ActionView::RecordIdentifier.dom_id(order, :show_page)}")
    live_shot('order_paid_after_return')
  end
end
