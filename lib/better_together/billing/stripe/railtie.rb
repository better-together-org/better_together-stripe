# frozen_string_literal: true

module BetterTogether
  module StripeGem
    class Railtie < ::Rails::Railtie
      config.to_prepare { BetterTogether::StripeGem.load_and_register! }
    end
  end
end
