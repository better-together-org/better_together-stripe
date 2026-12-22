# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Puts the taxes core worked out on an existing subscription's items. Without proration, so only invoices made
      # from now on change.
      class SubscriptionTaxes
        def initialize(client)
          @client = client
          @rates = TaxRates.new(client)
        end

        # True when the subscription differs from `taxes` (and, unless `dry_run`, was changed).
        def call(reference, taxes:, dry_run:, idempotency_key:)
          subscription = @client.v1.subscriptions.retrieve(reference, { expand: ['items.data.tax_rates', 'default_tax_rates'] })
          return false if subscription.status == 'canceled'

          items = subscription.items.data
          return false if items.all? { |item| same?(rates_on(item, subscription), taxes) }

          update(subscription, items, taxes, idempotency_key) unless dry_run
          true
        end

        private

        def rates_on(item, subscription) = item[:tax_rates].presence || subscription[:default_tax_rates] || []

        def same?(current, taxes)
          current.size == taxes.size && taxes.all? { |tax| current.any? { |rate| @rates.matches?(rate, tax) } }
        end

        # The key also names what is there now, so changing back to an earlier set the same day is not replayed away.
        def update(subscription, items, taxes, idempotency_key)
          ids = @rates.ids_for(taxes)
          before = items.flat_map { |item| rates_on(item, subscription).map(&:id) }.join(',')
          @client.v1.subscriptions.update(
            subscription.id,
            { items: items.map { |item| { id: item.id, tax_rates: ids.presence || '' } }, default_tax_rates: '',
              proration_behavior: 'none' },
            { idempotency_key: "#{idempotency_key}:#{Digest::SHA256.hexdigest(before)}" }
          )
        end
      end
    end
  end
end
