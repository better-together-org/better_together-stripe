# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # The events a webhook endpoint must send, on API_VERSION. Core acts on Events::TYPES; Pay mirrors charges,
      # subscriptions, customers and payment methods from the rest, and silently misses what the endpoint does not send.
      module WebhookEvents
        PAY = %w[
          charge.captured charge.refunded charge.succeeded charge.updated
          checkout.session.async_payment_succeeded checkout.session.completed
          customer.deleted customer.updated
          customer.subscription.created customer.subscription.deleted customer.subscription.trial_will_end
          customer.subscription.updated
          invoice.payment_action_required invoice.payment_failed invoice.upcoming invoice.updated
          payment_intent.succeeded
          payment_method.attached payment_method.automatically_updated payment_method.card_automatically_updated
          payment_method.detached payment_method.updated
        ].freeze
        # Pay listens for these and this integration has no use for them (Connect accounts).
        UNUSED = %w[account.updated].freeze

        def self.all = (Events::HANDLERS.keys | PAY).sort
      end
    end
  end
end
