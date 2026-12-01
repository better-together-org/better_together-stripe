# frozen_string_literal: true

require 'rails_helper'
require 'support/fake_stripe_client'

# Refunds made by core, refunds made in the Stripe dashboard, and disputes, all through the adapter.
RSpec.describe BetterTogether::Billing::Stripe::Adapter, '#process_event for refunds and disputes' do # rubocop:disable RSpec/SpecFilePathFormat
  include_context 'with orders fixtures'

  let(:stripe_adapter) { described_class.new(client_factory: ->(_context, **) { fake }) }
  let(:fake) { FakeStripeClient.new(refund:, dispute:) }
  let(:refund) { {} }
  let(:dispute) { {} }
  let(:context) { BetterTogether::Billing::ProcessorContext.new(platform: host_platform, processor: :stripe) }
  let(:order) { place_order }
  let(:payment) do
    BetterTogether::Billing::Payments::Create.call(order:, processor: 'stripe', amount_cents: 4500, idempotency_key: 'req-1')
                                             .tap { |created| BetterTogether::Billing::Payments::Succeed.call(created, reference: 'ch_1', amount_cents: 4500) }
  end
  let(:event_type) { 'stripe.refund.updated' }
  let(:event) do
    create(:better_together_billing_event, processor: 'stripe', event_type:,
                                           payload: { 'id' => 'evt_r', 'data' => { 'object' => { 'id' => 're_1' } } })
  end

  before do
    BetterTogether::Billing.register_processor(:stripe, -> { stripe_adapter })
    payment
  end

  def run = stripe_adapter.process_event(event:, context:)

  describe '#refund' do
    it 'refunds the charge with the key core recorded, and reports the refund' do
      result = stripe_adapter.refund(context:, payment_reference: 'ch_1', amount_cents: 1000, currency: 'USD', idempotency_key: 'ref-1',
                                     reason: 'requested_by_customer')

      expect(result).to have_attributes(reference: a_string_starting_with('refund_'), status: 'succeeded', amount_cents: 1000)
      expect(fake.refunds.calls.sole).to include(params: { charge: 'ch_1', amount: 1000, reason: 'requested_by_customer' },
                                                 opts: { idempotency_key: 'ref-1' })
    end

    it 'leaves out a reason Stripe does not know' do
      stripe_adapter.refund(context:, payment_reference: 'ch_1', amount_cents: 1000, currency: 'USD', idempotency_key: 'ref-2',
                            reason: 'goodwill')

      expect(fake.refunds.calls.sole[:params]).not_to have_key(:reason)
    end

    it 'reports a refund Stripe has not finished as pending' do
      pending = FakeStripeClient.new(refund: { status: 'pending' })
      other = described_class.new(client_factory: ->(_context, **) { pending })

      expect(other.refund(context:, payment_reference: 'ch_1', amount_cents: 500, currency: 'USD',
                          idempotency_key: 'k').status).to eq('pending')
    end

    it 'refuses with a safe message when Stripe rejects it' do
      allow(fake.refunds).to receive(:create).and_raise(Stripe::InvalidRequestError.new('secret detail', 'charge'))

      expect do
        stripe_adapter.refund(context:, payment_reference: 'ch_1', amount_cents: 500, currency: 'USD', idempotency_key: 'k')
      end.to raise_error(BetterTogether::Billing::ProcessorAdapter::LookupError, 'Stripe rejected the request.')
    end
  end

  describe 'a refund event' do
    let(:refund) { { id: 're_1', charge: 'ch_1', amount: 1000, status: 'succeeded' } }

    it 'settles a refund core made and was waiting on' do
      record = BetterTogether::Billing::Refunds::Record.call(payment:, amount_cents: 1000, idempotency_key: 'ref-1', status: 'pending',
                                                             processor_reference: 're_1')

      expect(run).to have_attributes(status: :processed, outcome_kind: :refund_issued)
      expect(record.reload.status).to eq('succeeded')
    end

    it 'records a refund made in the Stripe dashboard' do
      expect(run).to have_attributes(status: :processed, outcome_kind: :refund_issued)
      expect(payment.refunds.sole).to have_attributes(processor_reference: 're_1', amount_cents: 1000, status: 'succeeded')
    end

    it 'does not record the same refund twice' do
      2.times { run }

      expect(payment.refunds.count).to eq(1)
    end

    context 'when Stripe says it failed' do
      let(:refund) { { id: 're_1', charge: 'ch_1', amount: 1000, status: 'failed' } }

      it 'un-refunds the one core was waiting on and alerts the operators' do
        record = BetterTogether::Billing::Refunds::Record.call(payment:, amount_cents: 1000, idempotency_key: 'ref-1', status: 'pending',
                                                               processor_reference: 're_1')

        expect(run).to have_attributes(status: :alerted, outcome_kind: :refund_failed)
        expect(record.reload.status).to eq('failed')
      end
    end

    context 'when Stripe has not finished it' do
      let(:refund) { { id: 're_1', charge: 'ch_1', amount: 1000, status: 'pending' } }

      it 'waits without a kind' do
        expect(run).to have_attributes(status: :processed, outcome_kind: nil)
      end
    end

    context 'when the charge is not one of ours' do
      let(:refund) { { id: 're_1', charge: 'ch_other', amount: 1000, status: 'succeeded' } }

      it 'is ignored' do
        expect(run.status).to eq(:ignored)
      end
    end
  end

  describe 'a dispute event' do
    let(:event_type) { 'stripe.charge.dispute.created' }
    let(:dispute) { { id: 'dp_1', charge: 'ch_1', status: 'needs_response' } }

    it 'alerts the operators when one is opened and changes nothing' do
      expect(run).to have_attributes(status: :alerted, outcome_kind: :dispute_opened, subject: order)
      expect(payment.reload.status).to eq('succeeded')
    end

    context 'when the charge is not one of ours' do
      let(:dispute) { { id: 'dp_1', charge: 'ch_other', status: 'needs_response' } }

      it 'ignores it' do
        expect(run.status).to eq(:ignored)
      end
    end

    context 'when closed in our favour' do
      let(:event_type) { 'stripe.charge.dispute.closed' }
      let(:dispute) { { id: 'dp_1', charge: 'ch_1', status: 'won' } }

      it 'reports it resolved without an alert' do
        expect(run).to have_attributes(status: :processed, outcome_kind: :dispute_resolved)
      end
    end

    context 'when closed against us' do
      let(:event_type) { 'stripe.charge.dispute.closed' }
      let(:dispute) { { id: 'dp_1', charge: 'ch_1', status: 'lost' } }

      it 'alerts the operators' do
        expect(run).to have_attributes(status: :alerted, outcome_kind: :dispute_resolved)
      end
    end
  end
end
