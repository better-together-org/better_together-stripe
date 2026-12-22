# frozen_string_literal: true

$LOAD_PATH.push File.expand_path('lib', __dir__)

require 'better_together/billing/stripe/version'

Gem::Specification.new do |spec|
  spec.name          = 'better_together-stripe'
  spec.version       = BetterTogether::StripeGem::VERSION
  spec.authors       = ['Robert JJ Smith']
  spec.email         = ['rob@bettertogethersolutions.com']
  spec.summary       = 'Stripe payment processor for Better Together Community Engine billing.'
  spec.description   = 'Registers a Stripe processor adapter with the Community Engine billing contract, ' \
                       'built on the Pay gem. Core never calls Stripe; this gem does.'
  spec.homepage      = 'https://github.com/better-together-org/better_together-stripe'
  spec.license       = 'LGPL-3.0-or-later'
  spec.required_ruby_version = '>= 3.2' # rubocop:todo Gemspec/RequiredRubyVersion

  spec.files = Dir['lib/**/*', 'config/locales/*.yml', 'README.md', 'LICENSE*']
  spec.require_paths = ['lib']

  spec.add_dependency 'better_together', '>= 0.11.0'
  # Pay 13.9 and later require stripe 22; lift this with the stripe pin below.
  spec.add_dependency 'pay', '>= 13.4', '< 13.9'
  spec.add_dependency 'stripe', '~> 21.0'
  spec.metadata['rubygems_mfa_required'] = 'true'
end
