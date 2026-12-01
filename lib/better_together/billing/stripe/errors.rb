# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Turns any SDK failure into a LookupError whose message is safe to show a steward: no keys, no raw vendor text.
      module Errors
        module_function

        # `timeout:` bounds a call a person is waiting on; the SDK has no per-client timeout in version 21.
        def guard(timeout: nil, &)
          timeout ? Timeout.timeout(timeout, &) : yield
        rescue Client::NotConfigured => e
          raise ProcessorAdapter::LookupError, e.message
        rescue Timeout::Error, ::Stripe::RateLimitError, ::Stripe::APIConnectionError, ::Stripe::APIError
          raise ProcessorAdapter::LookupError, 'Stripe is unavailable right now. Try again shortly.'
        rescue ::Stripe::AuthenticationError, ::Stripe::PermissionError
          raise ProcessorAdapter::LookupError, 'Stripe did not accept the configured credentials.'
        rescue ::Stripe::InvalidRequestError, ::Stripe::StripeError => e
          log(e)
          raise ProcessorAdapter::LookupError, 'Stripe rejected the request.'
        end

        # Stripe's own words are for the operator's log only, never for a page.
        def log(error)
          code = error.respond_to?(:code) ? error.code : nil
          param = error.respond_to?(:param) ? error.param : nil
          Rails.logger.warn("[stripe] #{error.class} code=#{code} param=#{param}: #{error.message.to_s.truncate(300)}")
        end

        def missing?(error)
          error.is_a?(::Stripe::InvalidRequestError) && error.code == 'resource_missing'
        end
      end
    end
  end
end
