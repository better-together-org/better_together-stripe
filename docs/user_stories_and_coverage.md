# Stripe user stories, stakeholder requirements and test coverage

Mirrors Community Engine's `docs/billing/browser_coverage_matrix.md`: every story a person has with Stripe through Community Engine billing,
the **request** level spec that proves the server side, the **browser** spec that drives it through Capybara and Selenium, the **live** spec
that does it against a real Stripe test account, and the screenshots. A row is done only when every column that applies is filled.
`bin/check_stripe_matrix` fails if a row names a spec that does not exist or a spec is named by no row.

Layers:

- **Request**: `spec/better_together/**` and `spec/requests/**`. Hermetic, fake Stripe client, signed webhooks through the real Pay route.
- **Browser**: `spec/features/**`. Capybara with Selenium (Chromium in the test image), hermetic, Stripe faked behind the adapter.
- **Live**: `spec/live/**`, tag `:stripe_live`. A real browser pays on Stripe's hosted page in a TEST account and Stripe's real events are replayed,
  signed, into the app. Skipped unless `STRIPE_LIVE=1` and a test key are set (`bin/dc-live`).
- **Shots**: documentation screenshots from `spec/docs_screenshots/**` (desktop and mobile, plain and annotated), `bin/docs_screenshots`.

Status: a spec name means done and green; `-` means not yet written; `C core UI` means blocked on a core screen that does not exist yet; `n/a` means the layer does not apply. Live hosted-page rows are partly done: the browser reaches Stripe, shows the tax line and fills the card, but the return leg after Subscribe is not yet reliable (see README).

## Stakeholders and what each requires

| Stakeholder | Requires |
|---|---|
| Buyer | Pay by card without Stripe wording leaking into core pages; amounts, currency and tax match the order; a clear state when payment is processing, declined, cancelled or needs bank approval; a receipt; no double charge; manage the card; refunds that arrive. |
| Steward | Switch Stripe on with credentials from the environment; plans and prices synced and shown as synced, pending or failed with a plain reason and a retry; refund a sale and see it settle; see disputes; find and replay a stuck event; never see a secret. |
| Platform operator | Webhooks verified and idempotent; a replay or a forged call does nothing; test keys refused in production; secrets never in logs, job arguments or the database; one account, host platform only. |
| Finance and support | Every Stripe movement (charge, refund, dispute, renewal) reconciles to an order; disputes flagged; partial refunds exact; zero-decimal currencies right. |
| Security and compliance | No card data touches our servers; Stripe error text never shown; another platform's charge is never linked; payloads sanitized before storage. |
| Accessibility and locale | Every page this gem influences passes axe at WCAG 2.1 AA and fits a 320px phone; text is translated in en, es, fr and uk. |

## A. Setup and readiness (steward, operator)

| ID | Role | Story | Request | Browser | Live | Shots |
|---|---|---|---|---|---|---|
| A1 | operator | the adapter registers once, with a stable capability list | adapter_spec | n/a | n/a | n/a |
| A2 | operator | no key means Stripe is not offered and the message names no secret | client_spec, errors_spec | stripe_method_choice_spec | n/a | n/a |
| A3 | operator | the real SDK client builds with the installed stripe-ruby | client_spec | n/a | n/a | n/a |
| A4 | steward | a plan created in the steward form is pushed to Stripe and shows as synced | catalog_spec | stripe_method_choice_spec | hosted_checkout_spec | stripe_plans_spec |
| A5 | steward | an amount change makes a new Stripe price and leaves the old one | catalog_spec | n/a | n/a | n/a |
| A6 | steward | existing Stripe products and prices appear in the plan form lookups | lookups_spec | n/a | n/a | n/a |

## B. Buyer pays once

| ID | Role | Story | Request | Browser | Live | Shots |
|---|---|---|---|---|---|---|
| B1 | buyer | choose Stripe at checkout, go to Stripe, pay by card, come back to a paid order | checkout_spec | stripe_method_choice_spec | hosted_checkout_spec | stripe_checkout_spec, stripe_orders_spec |
| B2 | buyer | zero-decimal currency (JPY) charges the exact amount | checkout_spec | n/a | - | - |
| B3 | buyer | tax is billed as tax and the Stripe total equals the order total, added or included | tax_rates_spec | n/a | tax_total_spec | stripe_orders_spec |
| B11 | buyer | abroad, Stripe offers only the order currency at the order total | checkout_spec | n/a | single_currency_spec | - |
| B4 | buyer | a declined card leaves the order unpaid and offers another try | - | n/a | payment_outcomes_spec | - |
| B5 | buyer | cancel on Stripe returns to the order, unpaid, with a pay-again path | - | n/a | payment_outcomes_spec | - |
| B6 | buyer | back from Stripe before the webhook shows processing, then paid | - | n/a | hosted_checkout_spec | - |
| B7 | buyer | a card that needs 3-D Secure completes after the challenge, and fails cleanly when the challenge is failed | events_spec | n/a | payment_outcomes_spec | - |
| B8 | buyer | a delayed payment settles only when Stripe says it succeeded | events_spec, webhook_delivery_spec | n/a | - (card-only today; needs a delayed method on the account) | n/a |
| B9 | buyer | an expired session is released and cannot be paid | checkout_spec | n/a | - | - |
| B10 | buyer | the order page never shows Stripe error text | errors_spec | n/a | n/a | n/a |

## C. Subscriptions

| ID | Role | Story | Request | Browser | Live | Shots |
|---|---|---|---|---|---|---|
| C1 | buyer | subscribe monthly and the first invoice settles the order | events_spec | n/a | - | - |
| C2 | buyer | a renewal is invoiced on schedule (Stripe test clock), taxed and recorded as an order | renewal_orders_spec | n/a | taxed_renewal_spec | - |
| C3 | buyer | a failed renewal alerts and starts the grace period | renewal_events_spec | n/a | test_clock_renewal_spec | - |
| C4 | buyer | a second live subscription to the same plan is refused | checkout_spec | n/a | n/a | n/a |

## D. Refunds, disputes, portal, receipts

| ID | Role | Story | Request | Browser | Live | Shots |
|---|---|---|---|---|---|---|
| D1 | steward | a full refund reaches Stripe once per key and settles from the webhook | refunds_spec | n/a | - | - |
| D2 | steward | a partial refund is exact and the remainder can be refunded later | refunds_spec | n/a | - | stripe_orders_spec |
| D3 | steward | refunding more than is left is refused with a safe message | refunds_spec | n/a | - | n/a |
| D4 | steward | a failed refund is recorded as failed | events_spec | n/a | n/a | n/a |
| D5 | finance | a dispute on a real payment alerts the steward once and leaves the order paid (core has no dispute flag) | events_spec | n/a | payment_outcomes_spec | - |
| D6 | finance | a closed dispute updates the flag | events_spec | n/a | n/a | n/a |
| D7 | buyer | manage the card in Stripe's billing portal | portal_spec | C core UI | n/a | n/a |
| D8 | buyer | open Stripe's hosted receipt for a paid order | portal_spec | C core UI | - | n/a |

## E. Webhooks and operations

| ID | Role | Story | Request | Browser | Live | Shots |
|---|---|---|---|---|---|---|
| E1 | operator | a correctly signed delivery is accepted and settles the payment | webhook_delivery_spec | n/a | hosted_checkout_spec | n/a |
| E2 | operator | a replayed delivery changes nothing | webhook_delivery_spec | n/a | n/a | n/a |
| E3 | operator | a forged signature and a tampered body are refused | webhook_delivery_spec | n/a | n/a | n/a |
| E4 | operator | job arguments hold an event id, never the payload | webhook_delivery_spec | n/a | n/a | n/a |
| E5 | security | payloads are sanitized before they are stored | payload_sanitizer_spec | n/a | n/a | n/a |
| E6 | security | another platform's charge is never linked to our payment | events_spec | n/a | n/a | n/a |
| E7 | operator | live keys are refused outside production | client_spec | n/a | n/a | n/a |

## F. Accessibility and locale

| ID | Role | Story | Request | Browser | Live | Shots |
|---|---|---|---|---|---|---|
| F1 | buyer | the checkout method step and order page with Stripe are axe clean and fit 320px | n/a | stripe_method_choice_spec | n/a | stripe_checkout_spec |
| F2 | buyer | text the gem adds exists in en, es, fr and uk | - | n/a | n/a | n/a |

## G. Card journeys in the billing browser suite

`spec/e2e` runs Community Engine's billing browser suite with a card, through the screens a person uses. Story ids in this table are
Community Engine's (`docs/billing/user_stories_and_coverage.md`). By default it runs on the local app against a Stripe TEST account
(`STRIPE_LIVE=1`, events replayed). With `E2E_TARGET_URL` and `E2E_ACCOUNTS_FILE` it drives a test app listed in Community Engine's
`spec/e2e/targets.yml`, which receives Stripe's webhooks itself. No card is typed unless the Stripe page is a test session.

| Core stories | Journey | Spec |
|---|---|---|
| 1.2, 2.9, 4.1, 4.2, 4.3 | subscribe by card; tax (local), invoice and receipt PDFs, subscription in the account | card_checkout_spec |
| 2.12 | a declined card, then another card on the same order | card_checkout_spec |
| 4.4 | leave Stripe without paying, then cancel the order | card_checkout_spec |
| 4.4 | cancel a card subscription at the period end and keep it after all | card_subscription_spec |
| 4.5 | ask for another plan from the next period and withdraw it | card_subscription_spec |
| 4.6 | open Stripe's portal to manage the card | card_subscription_spec |
| 4.7, 4.8, 4.9 | ask for a refund, the steward approves, Stripe refunds the card | card_refund_spec |

