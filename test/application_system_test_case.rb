require "test_helper"
require "minitest/retry"

# Pin the browser used by system tests. Selenium Manager resolves both Chrome
# and chromedriver for this version (Chrome for Testing), including during
# Rails' driver preloading. Override locally with SE_BROWSER_VERSION=... when
# debugging another version.
PINNED_CHROME_VERSION = "157"
ENV["SE_BROWSER_VERSION"] ||= PINNED_CHROME_VERSION
require "selenium/webdriver"

PINNED_CHROME = Selenium::WebDriver::SeleniumManager.binary_paths(
  "--browser", "chrome",
  "--browser-version", ENV.fetch("SE_BROWSER_VERSION")
)
CHROME_BINARY = PINNED_CHROME.fetch("browser_path")
CHROMEDRIVER_PATH = PINNED_CHROME.fetch("driver_path")

# Rails preloads the driver before the driven_by block runs, and its preload
# only keeps the driver path (not the browser path). Pin the driver now so a
# system chromedriver can't be selected, and attach the browser binary below.
Selenium::WebDriver::Chrome::Service.driver_path = CHROMEDRIVER_PATH

expected_version = ENV.fetch("SE_BROWSER_VERSION")
chrome_version = IO.popen([ CHROME_BINARY, "--version" ], &:read)[/(\d+)\./, 1]
unless chrome_version == expected_version
  raise "Expected Chrome #{expected_version}, got #{chrome_version || "unknown"} at #{CHROME_BINARY}"
end

# Headless Chrome runs the whole suite in a single process against a Puma server
# in a background thread. Under that load, async transitions (post-login
# redirect + render, Turbo navigations, TomSelect dropdown close) can take
# longer than Capybara's 2s default, causing intermittent "element not found"
# flakes. Give them more slack.
Capybara.default_max_wait_time = 5

# Auto-retry flaky system tests. This file is only loaded for system-test runs,
# so unit/integration tests (run via `bin/rails test`) are never retried and
# real failures there still surface immediately.
Minitest::Retry.use!(retry_count: 2, verbose: true, io: $stdout)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 900 ] do |options|
    options.binary = CHROME_BINARY
    options.browser_version = expected_version
  end

  def sign_in_as(user, password: "password", expect_success: true)
    visit new_session_path
    submit_login(user, password)
    return unless expect_success

    # Successful logins redirect to the user's preferred home, which varies per
    # user, so synchronize on the always-present Logout link (in the nav on every
    # authenticated layout) rather than a specific landing page. Under
    # headless-Chrome load the first submit occasionally doesn't take (field/click
    # race), leaving us on the sign-in page — retry once before asserting.
    unless has_selector?("a", text: "Logout")
      submit_login(user, password) if has_field?("email_address")
      assert_selector "a", text: "Logout"
    end
  end

  private

  def submit_login(user, password)
    fill_in "email_address", with: user.email_address
    fill_in "password", with: password
    click_on "Sign in"
  end
end
