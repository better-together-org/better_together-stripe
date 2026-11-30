# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Holds a CE product and its prices on Stripe. Every write carries a key derived from core's own, so a retried job
      # never creates a second product or price. A Stripe price is immutable: an amount change is a new CatalogPrice
      # core already made, so this only creates prices that have no id and never edits or archives an amount.
      class Catalog
        REF_KEY = 'better_together_ref'

        def initialize(client)
          @client = client
        end

        def sync(item:, idempotency_key:)
          product_id = hold_product(item, idempotency_key)
          prices = item.prices.map { |price| hold_price(product_id, price, idempotency_key) }
          CatalogSyncResult.new(product_id:, prices:)
        end

        def price(id)
          price_info(@client.v1.prices.retrieve(id))
        rescue ::Stripe::InvalidRequestError => e
          raise unless Errors.missing?(e)
        end

        def product(id)
          stripe = @client.v1.products.retrieve(id)
          ProductInfo.new(product_id: stripe.id, name: stripe.name, description: stripe.description, active: stripe.active)
        rescue ::Stripe::InvalidRequestError => e
          raise unless Errors.missing?(e)
        end

        private

        def hold_product(item, key)
          return create_product(item, key) if item.processor_product_id.blank?

          update_product(item)
          item.processor_product_id
        end

        def create_product(item, key)
          params = { name: item.name, active: item.active ? true : false, metadata: { REF_KEY => item.ref.to_s } }
          params[:description] = item.description if item.description.present?
          @client.v1.products.create(params, { idempotency_key: "#{key}:product" }).id
        end

        # Name, description and active change only on a product this app created; one linked by hand is left alone.
        def update_product(item)
          id = item.processor_product_id
          return unless owned?(@client.v1.products.retrieve(id), item)

          @client.v1.products.update(id, { name: item.name, description: item.description.to_s, active: item.active ? true : false })
        end

        def owned?(product, item)
          product.metadata&.[](REF_KEY).to_s == item.ref.to_s
        end

        def hold_price(product_id, price, key)
          stripe = if price.processor_price_id.present?
                     @client.v1.prices.update(price.processor_price_id, { active: price.active ? true : false })
                   else
                     create_price(product_id, price, key)
                   end
          price_info(stripe, ref: price.ref)
        end

        def create_price(product_id, price, key)
          params = price_params(product_id, price).merge(recurring_terms(price))
          @client.v1.prices.create(params, { idempotency_key: "#{key}:price:#{price.ref}" })
        end

        def price_params(product_id, price)
          params = { product: product_id, currency: price.currency.to_s.downcase, unit_amount: price.amount_cents,
                     active: price.active ? true : false, metadata: { REF_KEY => price.ref.to_s } }
          params[:lookup_key] = price.lookup_key if price.lookup_key.present?
          params
        end

        def recurring_terms(price)
          return {} if price.interval.to_s == 'one_time'

          { recurring: { interval: price.interval, interval_count: price.interval_count || 1 } }
        end

        def price_info(stripe, ref: nil)
          recurring = stripe.recurring
          PriceInfo.new(price_id: stripe.id, product_id: stripe.product, amount_cents: stripe.unit_amount, currency: stripe.currency,
                        interval: recurring ? recurring.interval : 'one_time', interval_count: recurring&.interval_count || 1,
                        usage_type: recurring&.usage_type || 'licensed', active: stripe.active,
                        ref: ref || stripe.metadata&.[](REF_KEY), lookup_key: stripe.lookup_key)
        end
      end
    end
  end
end
