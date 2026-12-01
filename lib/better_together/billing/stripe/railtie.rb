# frozen_string_literal: true

module BetterTogether
  module StripeGem
    class Railtie < ::Rails::Railtie
      config.i18n.load_path += Dir[File.expand_path('../../../../config/locales/*.yml', __dir__)]
      config.to_prepare { BetterTogether::StripeGem.load_and_register! }
    end
  end
end
