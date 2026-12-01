# frozen_string_literal: true

require 'rails_helper'

# The buyer's checkout with Stripe offered, driven through a real browser (Capybara + Selenium + Chromium), Stripe faked
# behind the adapter. Proves the pages this gem influences render, are accessible and fit a phone.
RSpec.describe 'Checkout with Stripe offered', :js, :skip_host_setup, retry: 0 do
  include BetterTogether::CapybaraFeatureHelpers

  include_context 'with stripe as a payment method'

  let!(:stripe_plan) { create_stripe_plan(name: 'Stripe supporter', amount_cents: 1000) }

  it 'shows Stripe as a way to pay and the page is accessible and fits the phone' do
    capybara_login_as_user
    visit(checkout_path(stripe_plan, nil))
    choose_billing_address
    expect(page).to have_css('#billing-checkout-method-stripe', wait: 15)
    expect_axe_clean
    expect_fits_viewport
  end
end
