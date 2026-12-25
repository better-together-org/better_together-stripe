# frozen_string_literal: true

require 'rails_helper'

# A card subscription from the member's side: Stripe renews it, so the card is managed in Stripe's portal.
RSpec.describe 'Billing e2e: card subscriptions', STRIPE_E2E_TAG, :js, :no_auth, :skip_host_setup, retry: 0, type: :feature do
  include_context 'with a card billing e2e world'

  it 'cancels at the period end and keeps it after all', :aggregate_failures, story: %w[4.4] do
    subscribe_by_card
    open_first_subscription

    click_and_confirm('#subscription-cancel-btn')
    expect(page).to have_css('#subscription-resume-btn', wait: 30)
    settle_stripe
    open_first_subscription
    click_and_confirm_if_asked('#subscription-resume-btn')
    expect(page).to have_css('#subscription-cancel-btn', wait: 30)
  end

  it 'asks for another plan from the next period and withdraws it', :aggregate_failures, story: %w[4.5] do
    subscribe_by_card
    open_first_subscription
    expect(page).to have_css('#subscription-plan-change-next-only')

    click_and_confirm_if_asked('#subscription-plan-change-btn')
    expect(page).to have_css('#subscription-plan-change-pending', wait: 30)
    click_and_confirm_if_asked('#subscription-plan-change-withdraw-btn')
    expect(page).to have_no_css('#subscription-plan-change-pending', wait: 30)
  end

  it "opens Stripe's portal to manage the card", story: %w[4.6] do
    subscribe_by_card
    visit_billing
    find('#billing-hub-portal-button').click

    expect(page).to have_current_path(StripeE2eSteps::TEST_PORTAL, url: true, wait: 60)
  end
end
