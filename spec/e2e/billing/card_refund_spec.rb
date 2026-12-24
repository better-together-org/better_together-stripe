# frozen_string_literal: true

require 'rails_helper'

# Money going back to a card: the member asks, the steward approves, and Stripe makes the refund.
RSpec.describe 'Billing e2e: card refunds', STRIPE_E2E_TAG, :js, :no_auth, :skip_host_setup, retry: 0, type: :feature do
  include_context 'with a card billing e2e world'

  # rubocop:disable-next Metrics/AbcSize -- one step as a person does it
  def ask_for_refund(order)
    visit order[:path]
    click_link I18n.t('better_together.billing.refund_requests.ask_link')
    expect(page).to have_css('#billing-refund-request-form', wait: 20)
    select(find('#billing-refund-request-reason').all('option').last.text, from: 'billing-refund-request-reason')
    fill_in 'billing-refund-request-amount', with: '5.00'
    fill_in 'billing-refund-request-details', with: 'E2E: part back to the card'
    accept_refund_policy
    click_button 'billing-refund-request-submit'
    expect(page).to have_css('#billing-order-refund-requests', wait: 20)
  end

  # rubocop:disable-next Metrics/AbcSize -- one step as a person does it
  def accept_refund_policy
    return unless page.has_css?('#billing-refund-policy-accept', visible: :all, wait: 2)

    find('#billing-refund-policy-view').click
    expect(page).to have_css('#agreementModal.show #agreement_modal_frame', wait: 10)
    page.execute_script(<<~JS)
      const body = document.getElementById('agreement_modal_frame').closest('.modal-body');
      body.scrollTop = body.scrollHeight;
      body.dispatchEvent(new Event('scroll', { bubbles: true }));
    JS
    expect(page).to have_css("#billing-refund-policy-accept[data-better-together-agreement-enabled='true']", visible: :all, wait: 10)
    sleep 0.5
    find('#agreementModal .modal-footer [data-bs-dismiss="modal"]').click
    expect(page).to have_no_css('#agreementModal.show', wait: 10)
    find('#billing-refund-policy-accept').click
  end

  it 'refunds part of a card payment when the steward approves the request', :aggregate_failures, story: %w[4.7 4.8 4.9] do
    member = buyer_account
    order = subscribe_by_card(member)
    ask_for_refund(order)

    sign_in_to_target(steward_account)
    visit_billing('refund_requests')
    find('#billing-refund-requests-table tr', text: order[:number]).find("a[href*='/billing/refund_requests/']", match: :first).click
    fill_in 'billing-refund-decision-note', with: 'E2E approved'
    with_jobs do
      click_and_confirm_if_asked('#billing-refund-approve-btn')
      expect_notice
    end
    settle_stripe

    sign_in_to_target(member)
    eventually_shows(order[:path], 'E2E approved', within: '#billing-order-refund-requests')
    eventually_shows(order[:path], 'refunded', within: 'main')
  end
end
