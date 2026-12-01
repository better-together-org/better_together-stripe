# frozen_string_literal: true

require 'rails_helper'

# A real browser pays on Stripe's hosted page in a Stripe TEST account. Run with:
#   bin/dc-run bash -c 'STRIPE_LIVE=1 bundle exec rspec spec/live/hosted_checkout_spec.rb'
RSpec.describe 'Paying on Stripe hosted Checkout', :js, :no_auth, :skip_host_setup, :stripe_live, retry: 0, type: :feature do
  include BetterTogether::CapybaraFeatureHelpers
  include ActiveJob::TestHelper

  include_context 'with stripe as a payment method'

  let!(:stripe_plan) { create_stripe_plan(name: "Stripe supporter #{SecureRandom.hex(3)}", amount_cents: 1000, sync: true) }
  let(:started_at) { Time.zone.now - 5 }

  before { Current.platform = host_platform }

  after { Current.platform = nil }

  # Log in on the same host Stripe will send the buyer back to, so the session cookie is still valid on return.
  around do |example|
    Capybara.app_host = 'http://www.example.com'
    example.run
  ensure
    Capybara.app_host = nil
  end

  it 'takes a buyer to Stripe, pays by card, and comes back to a paid order' do
    skip 'Stripe plan did not sync' unless stripe_plan.processor_price_id.to_s.start_with?('price_')
    capybara_login_as_user
    order = place_checkout('stripe', target: stripe_plan)
    # Core's Pay form lets Turbo follow the redirect, which a cross-origin address refuses; until core sets data-turbo=false, do it here.
    page.execute_script("document.querySelectorAll('form[action$=\"/pay\"]').forEach(f => f.setAttribute('data-turbo', 'false'))")
    click_button I18n.t('better_together.billing.orders.pay_button')
    pay_on_hosted_checkout(card: :ok)
    expect(page).to have_current_path(%r{/billing/orders/#{order.id}}, wait: 90)
    # As in core's journeys, jobs run inline only while the action that queues them runs, so Pay's job, core's event job and
    # the entitlement sync all complete, and setup notifications queued earlier are left alone.
    perform_enqueued_jobs do
      replay_stripe_events(since: started_at).each { |type, status| expect(status).to eq(200), "#{type} answered #{status}" }
    end
    wait_for_status(order, 'paid')
    page.refresh
    expect(page).to have_css("##{ActionView::RecordIdentifier.dom_id(order, :show_page)}")
    live_shot('order_paid_after_return')
  end
end
