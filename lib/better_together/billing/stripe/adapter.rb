# frozen_string_literal: true

module BetterTogether
  module Billing
    # Stripe processor for Community Engine billing. Inside this namespace the vendor SDK is `::Stripe`.
    module Stripe
      VERSION = BetterTogether::StripeGem::VERSION
      # Pinned so a Stripe account upgrade never changes behaviour under us. Move it deliberately, with the tests.
      API_VERSION = '2026-12-16.endive'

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

        def capabilities = %i[checkout portal catalog_sync lookups refunds subscription_tax subscription_price_change]

        # Pay's ingestion allow-list, matched by prefix. Refund and dispute events join in B4.
        def webhook_event_types = Events::TYPES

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
          Errors.guard(timeout: 8) { Lookups.new(client(context, lookup: true)).call(kind:, search:, scope:, limit:) }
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

        # Stripe's hosted receipt for the charge the payment settled with, or nothing when Stripe cannot be reached.
        def receipt_url(context:, payment:)
          Errors.guard { Portal.new(client(context)).receipt_url(payment.processor_reference) }
        rescue ProcessorAdapter::LookupError
          nil
        end

        def sync_subscription_taxes(context:, subscription_reference:, taxes:, dry_run:, idempotency_key:)
          Errors.guard do
            SubscriptionTaxes.new(client(context)).call(subscription_reference, taxes:, dry_run:, idempotency_key:)
          end
        end

        def change_subscription_price(context:, subscription_reference:, from_reference:, to_reference:, idempotency_key:)
          Errors.guard do
            SubscriptionPrice.new(client(context)).call(subscription_reference, from: from_reference, to: to_reference, idempotency_key:)
          end
        end

        def create_portal_session(context:, owner:, return_url:)
          Errors.guard { Portal.new(client(context)).session_url(owner:, platform: context.platform, return_url:) }
        end

        # Refunds a charge. Stripe works out the currency from the charge, so it is not sent.
        def refund(context:, payment_reference:, amount_cents:, currency:, idempotency_key:, reason: nil) # rubocop:disable Lint/UnusedMethodArgument
          Errors.guard do
            stripe = client(context)
            charge = Charges.new(stripe).charge_for(payment_reference, platform: context.platform)
            Refunding.new(stripe).call(charge:, amount_cents:, idempotency_key:, reason:)
          end
        end

        # What Pay delivers for Stripe is a ::Stripe::Event, not a Hash. The platform and customer the event names let core
        # attribute it; the platform id is our own metadata, and an unknown platform is refused downstream.
        def normalize_webhook(vendor_event)
          object = vendor_event.data&.object
          {
            event_id: vendor_event.id,
            event_type: "stripe.#{vendor_event.type}",
            occurred_at: Time.zone.at(vendor_event.created),
            account_ref: vendor_event.try(:account),
            platform_id: object.try(:metadata)&.[]('bt_platform_id').presence,
            customer_ref: customer_ref(object),
            livemode: vendor_event.livemode,
            payload: vendor_event.to_hash.deep_stringify_keys
          }.compact
        end

        def sanitize_payload(payload) = PayloadSanitizer.call(payload)

        def process_event(event:, context:)
          return ignored(event) unless Events::TYPES.include?(event.event_type)

          Events.new(client(context), event:, context:).call
        rescue ::Stripe::RateLimitError, ::Stripe::APIConnectionError, ::Stripe::APIError
          BetterTogether::Billing::EventResult.new(status: :retry, retry_reason: 'stripe_unavailable')
        end

        private

        def ignored(event)
          BetterTogether::Billing::EventResult.new(status: :ignored, message: "#{event.event_type} is not handled")
        end

        def client(context, lookup: false) = @client_factory.call(context, lookup:)

        def customer_ref(object)
          return unless object

          customer = object.respond_to?(:customer) ? object.customer : nil
          customer.is_a?(String) ? customer : customer.try(:id)
        end
      end
    end
  end
end
