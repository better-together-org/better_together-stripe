# frozen_string_literal: true

require 'rails_helper'

# A real browser pays on Stripe's hosted page in a Stripe TEST account. Run with:
#   bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live/hosted_checkout_spec.rb'
RSpec.describe 'Paying on Stripe hosted Checkout', :js, :skip_host_setup, :stripe_live, retry: 0, type: :feature do
  include BetterTogether::CapybaraFeatureHelpers

  include_context 'with stripe as a payment method'

  let!(:stripe_plan) { create_stripe_plan(name: "Stripe supporter #{SecureRandom.hex(3)}", amount_cents: 1000, sync: true) }
  let(:started_at) { Time.zone.now - 5 }

  it 'takes a buyer to Stripe, pays by card, and comes back to a paid order' do
    skip 'Stripe plan did not sync' unless stripe_plan.processor_price_id.to_s.start_with?('price_')
    capybara_login_as_user
    order = place_checkout('stripe', target: stripe_plan)
    # Core's Pay form lets Turbo follow the redirect, which a cross-origin address refuses; until core sets data-turbo=false, do it here.
    page.execute_script("document.querySelectorAll('form[action$=\"/pay\"]').forEach(f => f.setAttribute('data-turbo', 'false'))")
    click_button I18n.t('better_together.billing.orders.pay_button')
    pay_on_hosted_checkout(card: :ok)
    expect(page).to have_current_path(%r{/billing/orders/#{order.id}}, wait: 90)
    replay_stripe_events(since: started_at).each { |type, status| expect(status).to eq(200), "#{type} answered #{status}" }
    perform_enqueued_jobs
    wait_for_status(order, 'paid')
    page.refresh
    expect(page).to have_css("#order_#{order.id}_show_page")
  end
end
