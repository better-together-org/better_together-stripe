# frozen_string_literal: true

# Card journeys on top of Community Engine's billing browser suite, run the same way: the local app by default, or a
# listed live test app with E2E_TARGET_URL (and E2E_ACCOUNTS_FILE). Locally Stripe is a real TEST account and its
# events are replayed into the app, so STRIPE_LIVE=1 and a test key are needed. A live app holds its own test key
# and receives Stripe's webhooks itself, so nothing is needed here.
module StripeE2eSteps
  TEST_CHECKOUT = %r{\Ahttps://checkout\.stripe\.com/.*cs_test_}
  TEST_PORTAL = %r{\Ahttps://billing\.stripe\.com/p/session[/?].*test_}

  # Places a card order as the signed-in member, without paying it.
  def order_by_card(plan_name)
    buy_plan(plan_name, 'stripe')
  end

  # From the order page to Stripe. No card is ever typed on a page that is not a test session.
  def go_to_stripe_from(order)
    visit order[:path]
    find('#billing-order-pay-btn').click
    expect(page).to have_current_path(TEST_CHECKOUT, url: true, wait: 60)
  end

  def pay_order_by_card(order, account, card: :ok)
    go_to_stripe_from(order)
    pay_on_hosted_checkout(card:, email: account.email, name: account.name || 'E2E Buyer', shot: false)
  end

  # Back from Stripe, then paid: locally the events are replayed, a live app gets them from Stripe.
  def expect_card_paid(order)
    expect(page).to have_current_path(/#{Regexp.escape(order[:path])}/, url: true, wait: 90)
    settle_stripe
    eventually_shows(order[:path], 'Paid', within: '.billing-order-status-badge')
  end

  def settle_stripe
    deliver_stripe_events if target.local?
  end

  def subscribe_by_card(account = buyer_account, plan_name = card_plan)
    sign_in_to_target(account)
    order = order_by_card(plan_name)
    pay_order_by_card(order, account)
    expect_card_paid(order)
    order
  end
end

RSpec.shared_context 'with a card billing e2e world' do
  include_context 'with a billing e2e world'

  include StripeLiveHelpers
  include StripeE2eSteps

  if BetterTogether::E2E::Target.current.local?
    include StripeJourneyHelpers

    let(:stripe_adapter) { BetterTogether::Billing::Stripe::Adapter.new }
    let!(:started_at) { Time.zone.now - 5 }
    let(:card_plan) { card_plans.first.name }

    before do
      BetterTogether::Billing.register_processor(:stripe, -> { stripe_adapter })
      Current.platform = host_platform
      card_plans
    end

    after { Current.platform = nil }

    # Stripe sends the buyer back to the platform's own address, where the session cookie is valid.
    around do |example|
      Capybara.app_host = 'http://www.example.com'
      example.run
    ensure
      Capybara.app_host = nil
    end

    # Two plans on the Stripe test account, so there is another plan to change to.
    let(:card_plans) do
      [1000, 1500].map { |cents| create_stripe_plan(name: "Card plan #{SecureRandom.hex(3)}", amount_cents: cents, sync: true) }
    end

    def deliver_stripe_events
      results = []
      perform_enqueued_jobs { results = replay_stripe_events(since: started_at) }
      results.each { |type, status| expect(status).to eq(200), "#{type} answered #{status}" }
    end
  else
    let(:card_plan) { target.catalog(:other_plan) }
  end
end

# The tag that goes with the target: locally a spec needs the Stripe test account and skips without it.
STRIPE_E2E_TAG = BetterTogether::E2E::Target.current.local? ? :stripe_live : :live_target
