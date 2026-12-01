# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'
require 'support/stripe_screenshots'

# Not run in normal CI. Generate with: bin/docs_screenshots
RSpec.describe 'Documentation screenshots for choosing Stripe at checkout',
               :docs_screenshot, :js, :skip_host_setup, retry: 0, type: :feature do
  include_context 'with stripe screenshots'

  let!(:stripe_plan) { create_stripe_plan(name: 'Stripe supporter', amount_cents: 1000) }

  it 'captures choosing Stripe as the way to pay' do
    capture_stripe_screen(
      'checkout_method', title: 'Checkout: paying by card with Stripe', story: 'As a buyer, I choose to pay by card.',
                         callouts: [['stripe', '#billing-checkout-methods', 'Pay by card', 'Stripe is listed once switched on.']]
    ) do
      capybara_login_as_user
      visit(checkout_path(stripe_plan, nil))
      choose_billing_address
      expect(page).to have_css('#billing-checkout-method-stripe', wait: 15)
      scroll_to(find('#billing-checkout-method-stripe'), align: :center)
    end
  end
end
