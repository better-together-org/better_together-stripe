# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Asks Stripe to give money back. Core records its idempotency key before calling, and the same key goes to Stripe, so a
      # retried approval never refunds twice. The result's reference is Stripe's refund id, which is how the later refund event
      # finds the refund core already recorded.
      class Refunding
        # The only reasons Stripe accepts; core's own reasons are not sent.
        REASONS = %w[duplicate fraudulent requested_by_customer].freeze
        STATUSES = { 'succeeded' => 'succeeded', 'pending' => 'pending', 'requires_action' => 'pending',
                     'failed' => 'failed', 'canceled' => 'failed' }.freeze

        def self.status(stripe_status) = STATUSES.fetch(stripe_status.to_s, 'pending')

        def initialize(client)
          @client = client
        end

        def call(charge:, amount_cents:, idempotency_key:, reason: nil)
          params = { charge:, amount: amount_cents }
          params[:reason] = reason.to_s if REASONS.include?(reason.to_s)
          refund = @client.v1.refunds.create(params, { idempotency_key: })
          RefundResult.new(reference: refund.id, status: self.class.status(refund.status), amount_cents: refund.amount)
        end
      end
    end
  end
end
