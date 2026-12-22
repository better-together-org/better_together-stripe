# frozen_string_literal: true

module BetterTogether
  module StripeGem
    class Railtie < ::Rails::Railtie
      config.i18n.load_path += Dir[File.expand_path('../../../../config/locales/*.yml', __dir__)]
      rake_tasks { load File.expand_path('../../../tasks/stripe_webhooks.rake', __dir__) }

      config.to_prepare { BetterTogether::StripeGem.load_and_register! }

      # The Pay and Manage buttons post a form that Stripe answers with a redirect to its hosted pages. A browser applies the
      # page's form-action directive to that redirect too, so `'self'` alone leaves the buyer stuck on the order page.
      HOSTED_ORIGINS = %w[https://checkout.stripe.com https://billing.stripe.com].freeze

      config.after_initialize do |app|
        policy = app.config.content_security_policy
        policy&.form_action(*policy.directives['form-action'].to_a, *HOSTED_ORIGINS)
      end
    end
  end
end
