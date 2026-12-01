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
        # `client_factory` is called with the context and `lookup:` and returns a Stripe client; specs pass a fake.
        def initialize(client_factory: Client.method(:build))
          super()
          @client_factory = client_factory
        end

        # Fields Stripe changes after creating the object. Prices are immutable, so amounts are create-only.
        FIELD_RULES = {
          name: :updatable, description: :updatable, active: :updatable,
          amount_cents: :create_only, currency: :create_only, billing_interval: :create_only, interval_count: :create_only
        }.freeze

        def processor_name = :stripe

        def capabilities = %i[checkout catalog_sync lookups]

        # Pay's ingestion allow-list, matched by prefix. Grows with the webhook stage (B3).
        def webhook_event_types = []

        def field_rules(_resource = :plan) = FIELD_RULES

        def lookup_kinds = Lookups::KINDS

        def sync_catalog_item(context:, item:, idempotency_key:)
          Errors.guard { Catalog.new(client(context)).sync(item:, idempotency_key:) }
        end

        def fetch_price(context:, processor_price_id:)
          Errors.guard { Catalog.new(client(context)).price(processor_price_id) }
        end

        def fetch_product(context:, processor_product_id:)
          Errors.guard { Catalog.new(client(context)).product(processor_product_id) }
        end

        def lookup(context:, kind:, search: nil, scope: {}, limit: 25)
          Errors.guard { Lookups.new(client(context, lookup: true)).call(kind:, search:, scope:, limit:) }
        end

        def create_checkout_session(context:, order:, payment:, success_url:, cancel_url:, idempotency_key:, metadata:,
                                    tax_cents:, included_tax_cents:, prices_include_tax:, mode:, lines:) # rubocop:disable Lint/UnusedMethodArgument
          Errors.guard do
            Checkout.new(client(context)).create(context:, order:, payment:, success_url:, cancel_url:, idempotency_key:, metadata:,
                                                 tax_cents:, mode:, lines:)
          end
        end

        def sync_checkout_session(context:, checkout_session_id:)
          Errors.guard { Checkout.new(client(context)).status(checkout_session_id) }
        end

        def release_payment(context:, payment:, idempotency_key:)
          Errors.guard { Checkout.new(client(context)).release(payment.processor_session_reference, idempotency_key:) }
        end

        # Stripe's own state for the payment's session; B3 grows this to the payment intent.
        def reconcile_payment(context:, payment:)
          Errors.guard { Checkout.new(client(context)).status(payment.processor_session_reference) }
        end

        # Stripe-hosted checkout handles any bank step itself, so there is no separate page to send the buyer to.
        def payment_action_url(context:, order:) = nil # rubocop:disable Lint/UnusedMethodArgument

        # The hosted receipt comes with the portal and receipts stage (B5).
        def receipt_url(context:, payment:) = nil # rubocop:disable Lint/UnusedMethodArgument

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

        private

        def client(context, lookup: false) = @client_factory.call(context, lookup:)
      end
    end
  end
end
