# frozen_string_literal: true

module BetterTogether
  module Billing
    module Stripe
      # Turns any SDK failure into a LookupError whose message is safe to show a steward: no keys, no raw vendor text.
      module Errors
        module_function

        def guard
          yield
        rescue Client::NotConfigured => e
          raise ProcessorAdapter::LookupError, e.message
        rescue ::Stripe::RateLimitError, ::Stripe::APIConnectionError, ::Stripe::APIError
          raise ProcessorAdapter::LookupError, 'Stripe is unavailable right now. Try again shortly.'
        rescue ::Stripe::AuthenticationError, ::Stripe::PermissionError
          raise ProcessorAdapter::LookupError, 'Stripe did not accept the configured credentials.'
        rescue ::Stripe::InvalidRequestError, ::Stripe::StripeError
          raise ProcessorAdapter::LookupError, 'Stripe rejected the request.'
        end

        def missing?(error)
          error.is_a?(::Stripe::InvalidRequestError) && error.code == 'resource_missing'
        end
      end
    end
  end
end
