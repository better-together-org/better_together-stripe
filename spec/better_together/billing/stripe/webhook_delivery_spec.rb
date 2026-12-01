# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

# A signed delivery to Pay's own endpoint, all the way to a settled payment. Pay checks the signature, core logs the event
# and queues a job by id, and the adapter fetches the session again and settles the payment.
RSpec.describe 'Stripe webhook delivery', type: :request do
  include ActiveJob::TestHelper

  include_context 'with orders fixtures'
  include_context 'with billing switched on'

  let(:secret) { 'whsec_spec' }
  let(:order) { place_order }
  let(:payment) do
    BetterTogether::Billing::Payments::Create.call(order:, processor: 'stripe', amount_cents: 4500, idempotency_key: 'req-1')
                                             .tap { |created| created.update!(processor_session_reference: 'cs_1') }
  end
  let(:session) do
    { id: 'cs_1', status: 'complete', payment_status: 'paid', mode: 'payment', amount_total: 4500,
      metadata: { 'bt_payment_id' => payment.id.to_s }, payment_intent: { id: 'pi_1', latest_charge: 'ch_1' } }
  end
  let(:fake) { FakeStripeClient.new(session:) }
  let(:body) do
    { id: 'evt_delivery_1', object: 'event', type: 'checkout.session.completed', created: 1_700_000_000, livemode: true,
      data: { object: { id: 'cs_1', object: 'checkout.session', customer: 'cus_1',
                        metadata: { bt_payment_id: payment.id.to_s, bt_platform_id: host_platform.id } } } }.to_json
  end

  def signed(payload, key: secret)
    timestamp = Time.zone.now
    signature = Stripe::Webhook::Signature.compute_signature(timestamp, payload, key)
    { 'CONTENT_TYPE' => 'application/json', 'HTTP_STRIPE_SIGNATURE' => Stripe::Webhook::Signature.generate_header(timestamp, signature) }
  end

  # Jobs run after the request answers, as they do in production (run inside the request, a mailer or notification job
  # would see the webhook's address and fail to build its own links).
  def deliver(headers: signed(body), payload: body)
    post '/pay/webhooks/stripe', params: payload, headers: headers
    return unless response.ok?

    # Pay's job queues core's job, which runs the adapter: go until the queue is empty.
    5.times { perform_enqueued_jobs if enqueued_jobs.any? }
  end

  def events = BetterTogether::Billing::Event.where(processor: 'stripe', event_id: 'evt_delivery_1')

  before do
    host! host_platform.platform_domains.find_by!(primary: true).hostname
    adapter = BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake })
    BetterTogether::Billing.register_processor(:stripe, -> { adapter })
    BetterTogether::Billing::WebhookSubscriptions.instance_variable_set(:@subscribed, nil)
    BetterTogether::Billing::WebhookSubscriptions.subscribe_all!
    allow(Pay::Stripe).to receive(:signing_secret).and_return(secret)
    customer = Pay::Customer.create!(owner: buyer, platform: host_platform, processor: 'stripe', processor_id: 'cus_1')
    Pay::Charge.create!(customer:, processor_id: 'ch_1', amount: 4500)
  end

  it 'settles the payment from a correctly signed delivery, linking the Pay charge' do
    payment
    deliver

    expect(response).to have_http_status(:ok)
    expect(events.sole).to have_attributes(platform_id: host_platform.id, processing_status: 'processed')
    expect(payment.reload).to have_attributes(status: 'succeeded', processor_reference: 'ch_1')
    expect(payment.pay_charge.processor_id).to eq('ch_1')
    expect(order.reload.status).to eq('paid')
  end

  it 'is idempotent when Stripe delivers the same event again' do
    payment
    2.times { deliver }

    expect(events.count).to eq(1)
    expect(payment.reload.status).to eq('succeeded')
  end

  it 'refuses a delivery signed with another secret and changes nothing' do
    payment
    deliver(headers: signed(body, key: 'whsec_forged'))

    expect(response.status).to be_between(400, 499)
    expect(events).to be_empty
    expect(payment.reload.status).to eq('pending')
  end

  it 'refuses a delivery whose body was changed after signing' do
    payment
    deliver(headers: signed(body), payload: body.sub('cs_1', 'cs_2'))

    expect(response.status).to be_between(400, 499)
    expect(events).to be_empty
  end

  it 'queues processing by event id and never carries the payload' do
    payment
    post '/pay/webhooks/stripe', params: body, headers: signed(body)

    expect(enqueued_jobs.to_s).not_to include('cs_1')
  end
end
