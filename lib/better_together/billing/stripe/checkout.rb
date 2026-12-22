# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Hosted Checkout for an order. Core says what to charge (lines, mode, tax); this maps that to a Checkout Session and
      # never works out an amount of its own.
      class Checkout
        RETURN_PARAM = 'checkout_session'
        # Marks a session whose tax is billed as tax rates, so its breakdown is what was charged.
        TAX_MODE = { 'bt_tax_mode' => 'rates' }.freeze
        # Stripe replaces this literal with the session id, so it must not be URL-encoded.
        SESSION_PLACEHOLDER = '{CHECKOUT_SESSION_ID}'
        # Stripe accepts an expiry between 30 minutes and 24 hours from now.
        MIN_LIFETIME = 31.minutes
        MAX_LIFETIME = 24.hours - 1.minute

        def initialize(client, customers: Customers.new(client))
          @client = client
          @customers = customers
        end

        def create(context:, order:, payment:, success_url:, cancel_url:, idempotency_key:, metadata:, tax_cents:, mode:, lines:)
          rated = lines.any? { |line| line.taxes.any? }
          params = session_params(order:, success_url:, cancel_url:, metadata: rated ? metadata.merge(TAX_MODE) : metadata, mode:)
                   .merge(customer: @customers.stripe_id(order:, context:),
                          line_items: line_items(lines, rated ? 0 : tax_cents.to_i, payment.currency))
          core_session(@client.v1.checkout.sessions.create(params, { idempotency_key: }), rated, tax_cents.to_i)
        end

        # Only what Stripe says about the session. Core matched the id to the payment before calling this.
        def status(session_id)
          session = @client.v1.checkout.sessions.retrieve(session_id)
          { status: session.payment_status, session_status: session.status }
        end

        # The session as Stripe has it now, with its payment intent so the charge is known.
        def fetch(session_id)
          @client.v1.checkout.sessions.retrieve(session_id, { expand: ['payment_intent', 'total_details.breakdown'] })
        end

        # Lets a session that can still be paid lapse, so a buyer cannot pay an order core has released.
        def release(session_id, idempotency_key:)
          return if session_id.blank?
          return unless @client.v1.checkout.sessions.retrieve(session_id).status == 'open'

          @client.v1.checkout.sessions.expire(session_id, {}, { idempotency_key: })
        end

        private

        # With tax rates Stripe works the tax out, so report what it added on top of the prices.
        def core_session(session, rated, tax_cents)
          if rated
            total = session[:amount_total]
            tax_cents = total && (total - session[:amount_subtotal])
          end
          CheckoutSession.new(url: session.url, reference: session.id, expires_at: Time.zone.at(session.expires_at), tax_cents:)
        end

        def session_params(order:, success_url:, cancel_url:, metadata:, mode:)
          meta = metadata.transform_keys(&:to_s).transform_values(&:to_s)
          # Adaptive Pricing would offer a converted amount core never worked out, whatever the Stripe Dashboard says.
          params = { mode: mode.to_s, success_url: return_url(success_url), cancel_url:, client_reference_id: order.id.to_s,
                     metadata: meta, adaptive_pricing: { enabled: false } }
          params[mode.to_s == 'subscription' ? :subscription_data : :payment_intent_data] = { metadata: meta }
          expiry = expires_at(order)
          params[:expires_at] = expiry if expiry
          params
        end

        def return_url(url)
          uri = URI.parse(url)
          query = [uri.query, "#{RETURN_PARAM}=#{SESSION_PLACEHOLDER}"].compact_blank.join('&')
          uri.query = query
          uri.to_s.gsub('%7B', '{').gsub('%7D', '}')
        end

        # The order is held until `expires_at`; the session follows it within what Stripe allows.
        def expires_at(order)
          held_until = order.try(:expires_at)
          return unless held_until

          lifetime = held_until - Time.current
          return if lifetime < MIN_LIFETIME

          (Time.current + [lifetime, MAX_LIFETIME].min).to_i
        end

        # Tax is billed as tax rates on the lines. A tax with no rate to name is charged as its own line instead.
        def line_items(lines, tax_cents, currency)
          rates = TaxRates.new(@client)
          items = lines.map do |line|
            line.taxes.any? ? line_item(line).merge(tax_rates: rates.ids_for(line.taxes)) : line_item(line)
          end
          items << tax_item(tax_cents, currency) if tax_cents.positive?
          items
        end

        def line_item(line)
          return { price: line.processor_price_id, quantity: line.quantity } unless line.inline?

          { price_data: inline(line.price_data), quantity: line.quantity }
        end

        def inline(price)
          data = { currency: price.currency.to_s.downcase, unit_amount: price.amount_cents,
                   product_data: { name: price.name.to_s.presence || 'Item' } }
          data[:product_data][:description] = price.description if price.description.present?
          data[:recurring] = { interval: price.interval, interval_count: price.interval_count || 1 } if price.recurring?
          data
        end

        def tax_item(tax_cents, currency)
          { price_data: { currency: currency.to_s.downcase, unit_amount: tax_cents,
                          product_data: { name: I18n.t('better_together.billing.stripe.tax_line') } }, quantity: 1 }
        end
      end
    end
  end
end
