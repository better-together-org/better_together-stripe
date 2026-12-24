# frozen_string_literal: true

# rubocop:disable Metrics/AbcSize, Layout/LineLength

require 'net/http'

# Specs tagged :stripe_live run against a real Stripe TEST account: a real browser pays on Stripe's hosted page, and the
# events Stripe really produced are replayed, signed, into the app under test (the same signed path Pay verifies in
# production). They skip unless STRIPE_LIVE=1 and the key is a test key, so the default suite stays offline.
module StripeLive
  TEST_KEY = /\A(sk|rk)_test_/

  module_function

  def enabled?
    ENV['STRIPE_LIVE'] == '1' && ENV.fetch('STRIPE_PRIVATE_KEY',
                                           '').match?(TEST_KEY) && ENV['STRIPE_SIGNING_SECRET'].to_s.start_with?('whsec_')
  end

  def skip_reason
    'Set STRIPE_LIVE=1 with a Stripe TEST key (STRIPE_PRIVATE_KEY) and STRIPE_SIGNING_SECRET to run against Stripe.'
  end

  def client
    ::Stripe::StripeClient.new(ENV.fetch('STRIPE_PRIVATE_KEY'), stripe_version: BetterTogether::Billing::Stripe::API_VERSION)
  end

  # Events Stripe has made since `since`, oldest first, as Stripe would deliver them to a webhook endpoint.
  def events_since(since, types: nil)
    list = client.v1.events.list({ created: { gte: since.to_i }, limit: 100 }).auto_paging_each.to_a
    list = list.select { |event| types.any? { |t| event.type.start_with?(t) } } if types
    list.sort_by { |event| [event.created, event.id] }.map { |event| as_delivered(event) }
  end

  # The events API renders an event in the account's default version, not the one a webhook endpoint on API_VERSION is
  # sent. With STRIPE_EVENT_CAPTURE (the output of `stripe listen --latest --format JSON`) that body is replayed instead.
  def as_delivered(event, wait: 90)
    path = ENV.fetch('STRIPE_EVENT_CAPTURE', nil)
    return event if path.blank?

    line = captured_line(path, event, wait)
    captured = ::Stripe::Event.construct_from(JSON.parse(line, symbolize_names: true))
    return captured if captured.api_version == BetterTogether::Billing::Stripe::API_VERSION

    raise "#{event.type} arrived as #{captured.api_version}, not #{BetterTogether::Billing::Stripe::API_VERSION}"
  end

  def captured_line(path, event, wait)
    deadline = Time.zone.now + wait
    loop do
      line = File.foreach(path).find { |l| l.start_with?('{') && l.include?(%("#{event.id}")) && l.end_with?("\n") }
      return line if line
      raise "#{event.type} #{event.id} never reached the Stripe CLI" if Time.zone.now > deadline

      sleep 1
    end
  end

  # Signs and posts one event to the app, exactly as Stripe does. Returns the HTTP status.
  def deliver(event, url:, host: nil)
    payload = event.to_json
    now = Time.zone.now
    signature = ::Stripe::Webhook::Signature.compute_signature(now, payload, ENV.fetch('STRIPE_SIGNING_SECRET'))
    header = ::Stripe::Webhook::Signature.generate_header(now, signature)
    uri = URI(url)
    request = Net::HTTP::Post.new(uri, 'Content-Type' => 'application/json', 'Stripe-Signature' => header)
    request['Host'] = host if host
    request.body = payload
    Net::HTTP.start(uri.host, uri.port, read_timeout: 30) { |http| http.request(request) }.code.to_i
  end
end

module StripeLiveHelpers
  CARDS = { ok: '4242424242424242', declined: '4000000000000002', three_d_secure: '4000002500003155',
            dispute: '4000000000000259', insufficient: '4000000000009995' }.freeze

  # Fills Stripe's hosted Checkout page with a test card and pays. The form lives in a Stripe frame; every wait is on the page.
  def pay_on_hosted_checkout(card: :ok, email: 'dev-buyer@example.test', name: 'Dev Buyer', shot: true)
    expect(page).to have_current_path(/checkout\.stripe\.com/, url: true, wait: 60), -> { "at #{page.current_url}" }
    in_any_frame do
      find('[data-testid=payment-accordion-wrapper]', wait: 1)
      # A customer Stripe already knows has the email filled in and no field for it.
      find('#linkAuthentication-emailInput').set(email) if email && page.has_css?('#linkAuthentication-emailInput', wait: 1)
      page.execute_script("Array.from(document.querySelectorAll('*')).find(e => e.children.length === 0 && e.textContent.trim() === 'Card').click()")
    end
    in_any_frame do
      find('#payment-numberInput', wait: 5).set(CARDS.fetch(card))
      find('#payment-expiryInput').set('1234')
      find('#payment-cvcInput').set('123')
      find('#payment-nameInput').set(name)
      find('#payment-countryInput').select('Canada') if page.has_css?('#payment-countryInput', wait: 1)
      find('#payment-postalCodeInput', wait: 1).set('A1A 1A1') if page.has_css?('#payment-postalCodeInput', wait: 1)
      live_shot('hosted_checkout_card') if shot
      find('[data-testid=payment-form-submit-button]').click
    end
  end

  # A real screenshot of a page we do not own (Stripe's), kept beside the annotated ones. Test data only: a TEST account and a test card.
  def live_shot(name)
    directory = File.expand_path('../../docs/screenshots/desktop', __dir__)
    FileUtils.mkdir_p(directory)
    page.save_screenshot(File.join(directory, "stripe_live_#{name}.png")) # rubocop:disable Lint/Debugger -- documentation capture, not debugging
  end

  def save_stripe_failure(label)
    directory = File.expand_path('../../tmp/capybara-artifacts', __dir__)
    FileUtils.mkdir_p(directory)
    name = File.join(directory, "stripe_live_line_#{label}")
    page.save_screenshot("#{name}.png") # rubocop:disable Lint/Debugger -- failure capture
    texts = [page.current_url.split('#').first, page.text]
    page.all('iframe', visible: :all).to_a.each do |frame|
      page.within_frame(frame) { texts << "--- frame\n#{page.text}" }
    rescue Selenium::WebDriver::Error::WebDriverError, Capybara::ElementNotFound
      next
    end
    File.write("#{name}.txt", texts.join("\n"))
  end

  # Runs the block inside the first Stripe frame where it succeeds: hosted Checkout puts its form in a frame.
  def in_any_frame(wait: 60)
    deadline = Time.zone.now + wait
    loop do
      page.all('iframe', visible: :all).to_a.each do |frame|
        page.within_frame(frame) { return yield }
      rescue Capybara::ElementNotFound, Selenium::WebDriver::Error::WebDriverError
        next
      end
      raise "nothing matched in any Stripe frame within #{wait}s" if Time.zone.now > deadline

      sleep 0.5
    end
  end

  # The 3-D Secure test challenge is a Stripe frame with a "Complete" (or "Fail") button.
  def complete_three_d_secure(outcome: :complete)
    frame = find("iframe[src*='three-ds-2-challenge']", match: :first, wait: 60)
    page.within_frame(frame) do
      page.within_frame(find('iframe', match: :first, wait: 30)) do
        click_button(outcome == :complete ? 'Complete' : 'Fail', wait: 30)
      end
    end
  end

  # Stripe makes some events a few seconds after the call that causes them.
  def wait_for_stripe_event(type, wait: 90)
    Timeout.timeout(wait) { sleep 3 until StripeLive.events_since(started_at, types: [type]).any? }
  end

  def replay_stripe_events(since:, url: nil, types: nil)
    target = url || "#{Capybara.current_session.server.base_url}/pay/webhooks/stripe"
    StripeLive.events_since(since, types:).map { |event| [event.type, StripeLive.deliver(event, url: target, host: URI(target).authority)] }
  end
end

# The setup every live journey shares: core's journey conventions, a plan synced to the Stripe TEST account, and browsing on the
# platform's own host so the buyer's session survives Stripe's return redirect.
RSpec.shared_context 'with a live stripe buyer' do
  include BetterTogether::CapybaraFeatureHelpers
  include ActiveJob::TestHelper

  include_context 'with stripe as a payment method'

  let!(:stripe_plan) { create_stripe_plan(name: "Stripe supporter #{SecureRandom.hex(3)}", amount_cents: 1000, sync: true) }
  let(:started_at) { Time.zone.now - 5 }

  before { Current.platform = host_platform }

  after { Current.platform = nil }

  around do |example|
    Capybara.app_host = 'http://www.example.com'
    example.run
  ensure
    Capybara.app_host = nil
  end

  # Signs in, places the order and presses Pay, which sends the browser to Stripe. Returns the order.
  def go_to_stripe(stripe_customer: nil, **address)
    skip 'Stripe plan did not sync' unless stripe_plan.processor_price_id.to_s.start_with?('price_')
    capybara_login_as_user
    adopt_stripe_customer(stripe_customer) if stripe_customer
    order = place_checkout('stripe', target: stripe_plan, **address)
    # Core's Pay form lets Turbo follow the redirect, which a cross-origin address refuses; until core sets data-turbo=false, do it here.
    page.execute_script("document.querySelectorAll('form[action$=\"/pay\"]').forEach(f => f.setAttribute('data-turbo', 'false'))")
    click_button I18n.t('better_together.billing.orders.pay_button')
    order
  end

  # Makes a Stripe customer the signed-in buyer's, so what Stripe does for it (such as a test clock's renewals) reaches them.
  def adopt_stripe_customer(stripe_customer)
    person = BetterTogether::User.find_by!(email: 'user@example.test').person
    person.add_payment_processor(:stripe, platform: host_platform).update!(processor_id: stripe_customer)
  end

  # Replays what Stripe produced so far, signed, and lets the job chain finish. Returns [type, http status] pairs.
  def deliver_stripe_events(types: nil)
    results = []
    perform_enqueued_jobs { results = replay_stripe_events(since: started_at, types:) }
    results.each { |type, status| expect(status).to eq(200), "#{type} answered #{status}" }
  end
end

RSpec.configure do |config|
  config.include StripeLiveHelpers, :stripe_live
  config.before(:each, :stripe_live) do
    skip StripeLive.skip_reason unless StripeLive.enabled?
    WebMock.allow_net_connect!
  end
  config.after(:each, :stripe_live) { WebMock.disable_net_connect!(allow_localhost: true) }
  # On failure keep what the browser showed, Stripe's frames included (test-mode data only); CI uploads this directory.
  config.after(:each, :stripe_live) do |example|
    save_stripe_failure(example.metadata[:line_number]) if example.exception && !example.skipped?
  end
end
# rubocop:enable Metrics/AbcSize, Layout/LineLength
