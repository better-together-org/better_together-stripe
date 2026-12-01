# frozen_string_literal: true

# Kept outside BetterTogether::Billing on purpose: the gemspec loads this file before Rails boots, and
# reopening that module this early would stop Zeitwerk loading core's own definition of it.
module BetterTogether
  module StripeGem
    VERSION = '0.1.0'
  end
end
