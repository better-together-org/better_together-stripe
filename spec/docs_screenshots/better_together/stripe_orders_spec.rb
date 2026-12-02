# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'
require 'support/stripe_screenshots'

# Not run in normal CI. Generate with: bin/docs_screenshots
RSpec.describe 'Documentation screenshots for an order paid through Stripe',
               :docs_screenshot, :js, :skip_host_setup, retry: 0, type: :feature do
  include_context 'with stripe screenshots'

  let!(:stripe_plan) { create_stripe_plan(name: 'Stripe supporter', amount_cents: 1000) }
  # Placed once, in the first device's browser; each device then signs in again for its own pass.
  let(:order) { place_checkout('stripe', target: stripe_plan) }
  let(:payment) { order.payments.first }

  def dom(record, part) = "##{ActionView::RecordIdentifier.dom_id(record, part)}"

  it 'captures an order waiting for payment, then paid, then refunded in part' do
    capture_stripe_screen(
      'order_awaiting_payment', title: 'Order: ready to pay on Stripe', story: 'As a buyer, I am sent to Stripe to pay.',
                                callouts: lambda {
                                  [['pay', '#billing-order-pay-card', 'Pay now', 'Goes to Stripe; no card data touches this site.'],
                                   ['balance', dom(order, :balance), 'Balance', 'What is still to pay.']]
                                }
    ) do
      sign_in_as(:buyer)
      @placed ||= order
      visit billing_path("orders/#{order.id}")
      expect(page).to have_css(dom(order, :show_page))
      scroll_to(find('#billing-order-pay-card'), align: :center)
    end

    BetterTogether::Billing::Payments::Succeed.call(payment, reference: 'ch_screenshot', amount_cents: payment.amount_cents)
    capture_stripe_screen(
      'order_paid', title: 'Order: paid', story: 'As a buyer, I come back to a paid order.',
                    callouts: -> { [['paid', dom(order, :paid), 'Paid', 'Shown once Stripe confirms the money arrived.']] }
    ) do
      sign_in_as(:buyer)
      visit billing_path("orders/#{order.id}")
      expect(page).to have_css(dom(order, :show_page))
      scroll_to(find(dom(order, :paid)), align: :center)
    end

    refund = BetterTogether::Billing::Refunds::Record.call(payment: payment.reload, amount_cents: 400, idempotency_key: 'shot-refund',
                                                           status: 'succeeded', processor_reference: 're_screenshot')
    capture_stripe_screen(
      'sale_partially_refunded', role: 'platform_manager', title: 'Sale: partly refunded',
                                 story: 'As a steward, I refunded part of a sale and can see what is left.',
                                 callouts: [['refunds', '#billing-order-refunds', 'Refunds', 'Each refund shows its amount and status.']]
    ) do
      sign_in_as(:steward)
      visit billing_path("sales/#{order.id}")
      expect(page).to have_css('#billing-order-refunds', wait: 10)
      scroll_to(find('#billing-order-refunds'), align: :center)
    end
    expect(refund.status).to eq('succeeded')
  end
end
