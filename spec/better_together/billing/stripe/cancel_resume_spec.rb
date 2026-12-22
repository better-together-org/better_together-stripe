# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

# Core's cancel and resume on a Stripe subscription go to Stripe through Pay and keep its row in step.
RSpec.describe 'Stripe subscription cancel and resume' do # rubocop:disable RSpec/DescribeClass
  include_context 'with orders fixtures'

  let(:ends_at) { 1.month.from_now.to_i }
  let(:fake) { FakeStripeClient.new(subscription: { id: 'sub_1', cancel_at: ends_at }) }
  let(:pay_subscription) do
    customer = Pay::Stripe::Customer.create!(owner: buyer, platform: host_platform, processor: 'stripe', processor_id: 'cus_1')
    Pay::Stripe::Subscription.create!(customer:, name: 'default', processor_id: 'sub_1', processor_plan: 'price_1', status: 'active',
                                      current_period_end: Time.zone.at(ends_at))
  end

  before { allow(Pay::Stripe).to receive(:client).and_return(fake) }

  it 'cancels at the end of the period at Stripe' do
    pay_subscription.cancel

    expect(fake.subscriptions.calls.last).to include(verb: :update, id: 'sub_1')
    expect(fake.subscriptions.calls.last[:params]).to include(cancel_at_period_end: true)
    expect(pay_subscription.reload.ends_at).to eq(Time.zone.at(ends_at))
  end

  it 'resumes at Stripe' do
    pay_subscription.update!(ends_at: Time.zone.at(ends_at))

    pay_subscription.resume

    expect(fake.subscriptions.calls.last[:params]).to include(cancel_at_period_end: false)
    expect(pay_subscription.reload.ends_at).to be_nil
  end
end
