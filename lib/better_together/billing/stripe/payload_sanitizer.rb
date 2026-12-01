# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # What of a Stripe event may be shown to an operator: ids, states and amounts, per object type. Names, emails, addresses,
      # card details and free text are never in it, and nothing is kept for a kind of object not listed here.
      module PayloadSanitizer
        ENVELOPE = %w[id type created livemode api_version].freeze
        COMMON = %w[id object status].freeze
        OBJECT_KEYS = {
          'checkout.session' => %w[payment_status mode currency amount_total amount_subtotal payment_intent subscription invoice
                                   expires_at],
          'payment_intent' => %w[amount currency latest_charge],
          'charge' => %w[amount amount_refunded currency paid refunded payment_intent],
          'invoice' => %w[amount_due amount_paid currency subscription billing_reason],
          'subscription' => %w[cancel_at_period_end current_period_end current_period_start],
          'refund' => %w[amount currency charge payment_intent reason],
          'dispute' => %w[amount currency charge reason]
        }.freeze

        module_function

        def call(payload)
          payload = payload.to_h.deep_stringify_keys
          kept = payload.slice(*ENVELOPE)
          kept['data'] = { 'object' => object(payload.dig('data', 'object').to_h) }
          kept
        end

        def object(raw)
          kept = raw.slice(*COMMON, *OBJECT_KEYS.fetch(raw['object'].to_s, [])).transform_values do |value|
            value.is_a?(Hash) ? value['id'] : value
          end
          kept['metadata'] = own_metadata(raw['metadata']) if raw['metadata'].present?
          kept
        end

        def own_metadata(metadata) = metadata.to_h.select { |key, _| key.to_s.start_with?('bt_') }
      end
    end
  end
end
