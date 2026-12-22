# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Moves one line of a subscription to another price from the next invoice: no proration, so nothing is charged or
      # credited now and the billing date stays.
      class SubscriptionPrice
        def initialize(client)
          @client = client
        end

        def call(reference, from:, to:, idempotency_key:)
          items = @client.v1.subscriptions.retrieve(reference).items.data
          return true if items.any? { |item| item.price.id == to }

          item = items.find { |line| line.price.id == from }
          raise ProcessorAdapter::LookupError, 'that subscription has no line at that price' unless item

          move(reference, item.id, to, idempotency_key)
          true
        end

        private

        def move(reference, item_id, price, idempotency_key)
          @client.v1.subscriptions.update(reference, { items: [{ id: item_id, price: }], proration_behavior: 'none' },
                                          { idempotency_key: })
        end
      end
    end
  end
end
