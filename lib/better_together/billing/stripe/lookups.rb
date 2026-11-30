# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Option lists for the plan form's processor-backed selects. Runs while a person waits, so it is bounded and uncached.
      class Lookups
        KINDS = %i[products prices].freeze

        def initialize(client)
          @client = client
        end

        def call(kind:, search: nil, scope: {}, limit: 25)
          limit = limit.to_i.clamp(1, 50)
          case kind.to_sym
          when :products then products(search.to_s.strip, limit)
          when :prices then prices((scope || {}).with_indifferent_access[:product], limit)
          else raise ArgumentError, "unknown lookup kind #{kind.inspect}"
          end
        end

        private

        # Fetches one page of active products and filters by name here: Stripe's search is eventually consistent, so a
        # product made a moment ago would be missing from it.
        def products(search, limit)
          list = matching(@client.v1.products.list({ active: true, limit: 100 }).data, search)
          list.first(limit).map { |product| LookupOption.new(value: product.id, text: "#{product.name} (#{product.id})") }
        end

        def matching(products, search)
          return products if search.blank?

          products.select { |product| product.name.to_s.downcase.include?(search.downcase) }
        end

        def prices(product_id, limit)
          params = { active: true, limit: }
          params[:product] = product_id if product_id.present?
          @client.v1.prices.list(params).data.map { |price| LookupOption.new(value: price.id, text: describe(price)) }
        end

        def describe(price)
          money = format('%<code>s %<amount>.2f', code: price.currency.to_s.upcase, amount: price.unit_amount.to_i / 100.0)
          interval = price.recurring ? " / #{price.recurring.interval}" : ''
          "#{money}#{interval} (#{price.id})"
        end
      end
    end
  end
end
