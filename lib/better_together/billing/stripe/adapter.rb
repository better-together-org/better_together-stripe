# frozen_string_literal: true

module BetterTogether
  module Billing
    # Stripe processor for Community Engine billing. Inside this namespace the vendor SDK is `::Stripe`.
    module Stripe
      VERSION = BetterTogether::StripeGem::VERSION
      # Pinned so a Stripe account upgrade never changes behaviour under us. Move it deliberately, with the tests.
      API_VERSION = '2026-11-18.endive'

      # Registers once; a code reload calls this again and must not add a second entry.
      def self.register!
        return if BetterTogether::Billing.processor_names.include?(:stripe)

        BetterTogether::Billing.register_processor(:stripe) { Adapter.new }
      end

      # Stripe behind the Community Engine processor contract. Capabilities are added stage by stage
      # (catalog, checkout, webhooks, refunds, portal); until then it advertises none and refuses them all.
      class Adapter < BetterTogether::Billing::ProcessorAdapter
        # Fields Stripe changes after creating the object. Prices are immutable, so amounts are create-only.
        FIELD_RULES = {
          name: :updatable, description: :updatable, active: :updatable,
          amount_cents: :create_only, currency: :create_only, billing_interval: :create_only, interval_count: :create_only
        }.freeze

        def processor_name = :stripe

        def capabilities = []

        # Pay's ingestion allow-list, matched by prefix. Grows with the webhook stage (B3).
        def webhook_event_types = []

        def field_rules(_resource = :plan) = FIELD_RULES

        # What Pay delivers for Stripe is a ::Stripe::Event, not a Hash.
        def normalize_webhook(vendor_event)
          {
            event_id: vendor_event.id,
            event_type: "stripe.#{vendor_event.type}",
            occurred_at: Time.zone.at(vendor_event.created),
            account_ref: vendor_event.try(:account),
            livemode: vendor_event.livemode,
            payload: vendor_event.to_hash.deep_stringify_keys
          }
        end

        # B0 keeps only identifiers and drops everything else. B3 replaces this with a per-object allow-list.
        def sanitize_payload(payload)
          payload = payload.deep_stringify_keys
          kept = payload.slice('id', 'type', 'created', 'livemode', 'api_version')
          kept['data'] = { 'object' => payload.dig('data', 'object')&.slice('id', 'object', 'status') || {} }
          kept
        end

        def process_event(event:, context:) # rubocop:disable Lint/UnusedMethodArgument
          BetterTogether::Billing::EventResult.new(status: :ignored, message: "stripe #{event.event_type} is not handled yet")
        end
      end
    end
  end
end
