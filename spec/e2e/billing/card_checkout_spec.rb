# frozen_string_literal: true

require 'rails_helper'

# Paying by card on Stripe's own page: a first subscription with its paperwork, a declined card, and backing out.
RSpec.describe 'Billing e2e: card checkout', STRIPE_E2E_TAG, :js, :no_auth, :skip_host_setup, retry: 0, type: :feature do
  include_context 'with a card billing e2e world'

  it 'subscribes by card, with tax, invoice, receipt and the subscription in the account',
     :aggregate_failures, story: %w[1.2 2.9 4.1 4.2 4.3] do
    order = subscribe_by_card

    expect(page).to have_css('main', text: /(HST|GST|QST) \(\d/) if target.local?
    eventually_shows(order[:path], '', within: '.billing-order-receipt-download')
    expect(fetch_download('.billing-order-invoice-download')).to eq([200, '%PDF'])
    expect(fetch_download('.billing-order-receipt-download')).to eq([200, '%PDF'])
    visit_billing
    expect(page).to have_css('#billing-hub-page', text: card_plan)
    open_first_subscription
    expect(page).to have_css('#subscription-through', text: /\d{4}/)
  end

  it 'keeps the order unpaid after a declined card, and takes another card on the same order', :aggregate_failures, story: %w[2.12] do
    account = buyer_account
    sign_in_to_target(account)
    order = order_by_card(card_plan)

    pay_order_by_card(order, account, card: :declined)
    expect(in_any_frame(wait: 30) { page.assert_text(/declined/i, wait: 1) }).to be(true)
    in_any_frame { find('#payment-numberInput', wait: 5).set(StripeLiveHelpers::CARDS.fetch(:ok)) }
    in_any_frame { find('[data-testid=payment-form-submit-button]').click }
    expect_card_paid(order)
  end

  it 'comes back unpaid when the buyer leaves Stripe, and lets them cancel the order', :aggregate_failures, story: %w[4.4] do
    sign_in_to_target(buyer_account)
    order = order_by_card(card_plan)
    go_to_stripe_from(order)
    find('[data-testid=business-link]', wait: 30).click

    expect(page).to have_current_path(/#{Regexp.escape(order[:path])}/, url: true, wait: 60)
    expect(page).to have_css('#billing-order-pay-btn')
    click_and_confirm('#billing-order-cancel-btn')
    eventually_shows(order[:path], 'Cancelled', within: '.billing-order-status-badge')
  end
end
