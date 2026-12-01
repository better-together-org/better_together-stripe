# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # The Stripe customer for a buyer on one platform. Pay keeps the customer row (platform-aware); this fills in
      # Stripe's id the first time, with our own client so the platform's key is used and no global key is touched.
      class Customers
        def initialize(client)
          @client = client
        end

        def stripe_id(order:, context:)
          customer = order.buyer.add_payment_processor(:stripe, platform: context.platform)
          return customer.processor_id if customer.processor_id.present?

          created = @client.v1.customers.create(attributes(order), { idempotency_key: "customer:#{customer.id}" })
          customer.update!(processor_id: created.id)
          created.id
        end

        private

        def attributes(order)
          { email: order.buyer_email.presence, name: order.buyer.try(:name).presence,
            metadata: { 'bt_person_id' => order.buyer_id.to_s } }.compact
        end
      end
    end
  end
end
