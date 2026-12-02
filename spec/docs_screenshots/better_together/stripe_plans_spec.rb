# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'
require 'support/stripe_screenshots'

# Not run in normal CI. Generate with: bin/docs_screenshots
RSpec.describe 'Documentation screenshots for a plan sold through Stripe',
               :docs_screenshot, :js, :skip_host_setup, retry: 0, type: :feature do
  include_context 'with stripe screenshots'

  let!(:stripe_plan) { create_stripe_plan(name: 'Stripe supporter', amount_cents: 1000, sync: true) }

  it 'captures a steward seeing the plan synced to Stripe' do
    dom = ->(part) { "##{ActionView::RecordIdentifier.dom_id(stripe_plan, part)}" }
    capture_stripe_screen(
      'plan_synced', role: 'platform_manager', title: 'Plan: synced to Stripe',
                     story: 'As a steward, I see my plan has been created on Stripe.',
                     callouts: [['status', dom.call(:sync_status), 'Sync state', 'Shows synced, pending or failed with a plain reason.'],
                                ['ids', dom.call(:processor_price_id), 'Stripe price',
                                 'The price Stripe will charge; an amount change makes a new one.']]
    ) do
      capybara_login_as_platform_manager
      visit billing_path("plans/#{stripe_plan.id}")
      expect(page).to have_css(dom.call(:sync_status), wait: 15)
      scroll_to(find(dom.call(:sync_status)), align: :center)
    end
  end
end
