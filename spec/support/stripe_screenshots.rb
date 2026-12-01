# frozen_string_literal: true

# Shared pieces for the documentation screenshot specs: Stripe faked behind the adapter so every state can be reached and
# captured without a network, using Community Engine's own screenshot engine (desktop and mobile, plain and annotated).
# The engine writes under its own root, which for an installed gem is read-only and not ours: keep this gem's shots in its repo.
SCREENSHOT_ROOT = Pathname.new(File.expand_path('../../docs/screenshots', __dir__)).freeze unless defined?(SCREENSHOT_ROOT)

RSpec.shared_context 'with stripe screenshots' do
  include BetterTogether::CapybaraFeatureHelpers

  include_context 'with stripe as a payment method'

  let(:fake_stripe) { FakeStripeClient.new }
  let(:stripe_adapter) { BetterTogether::Billing::Stripe::Adapter.new(client_factory: ->(_context, **) { fake_stripe }) }

  before do
    stub_const('BetterTogether::CapybaraScreenshotEngine::SCREENSHOT_ROOT', SCREENSHOT_ROOT)
    skip 'Set RUN_DOCS_SCREENSHOTS=1 to generate documentation screenshots.' unless ENV['RUN_DOCS_SCREENSHOTS'] == '1'
    Current.platform = host_platform
  end

  after { Current.platform = nil }

  def screenshot_metadata(flow:, role:)
    { locale: I18n.default_locale, role:, feature_set: 'stripe', flow:, source_spec: self.class.metadata[:file_path] }
  end

  # `callouts` is a list of [id, selector, title, bullet], or a lambda returning one when the selectors need records that
  # only exist once the page has been reached. The engine reads its callouts after the block runs, so they are filled in then.
  def capture_stripe_screen(name, title:, story:, callouts:, role: 'buyer', &block)
    resolved = callouts.respond_to?(:call) ? [] : callouts
    shaped = []
    narrative = { title:, audience: [role], journey_step: story, callouts: [],
                  accessibility_notes: 'Every callout targets a labelled region; text is translated in en, es, fr and uk.' }
    BetterTogether::CapybaraScreenshotEngine.capture(
      "stripe_#{name}", device: :both, metadata: screenshot_metadata(flow: "stripe_#{name}", role:), callouts: shaped, narrative:
    ) do
      block.call
      resolved = callouts.call if callouts.respond_to?(:call)
      shaped.replace(resolved.map { |id, selector, heading, bullet| { id:, selector:, title: heading, bullets: [bullet] } })
      narrative[:callouts].replace(resolved.map { |id, _s, heading, bullet| { id:, title: heading, description: bullet } })
    end
  end
end
