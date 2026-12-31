require "test_helper"

# Capybara 3.40.0 resets Chrome between tests by clearing storage for the
# origin "*", which Chrome 158 and later reject as "not a valid URL"
# (teamcapybara/capybara#2865). Until Capybara ships a fix, clear cookies
# everywhere and storage for the app server's own origin instead.
module ClearStorageForAppOrigin
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super("Network.clearBrowserCookies")
    origin = Capybara.current_session.server&.base_url
    super(cmd, params.merge(origin: origin)) if origin
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ClearStorageForAppOrigin)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ]

  # Allow real HTTP connections for system tests (WebDriver needs it)
  setup do
    WebMock.allow_net_connect!
  end

  # Localhost stays open afterwards. Capybara shuts the browser down at exit,
  # long after the last teardown has run, and closing the door on the driver's
  # own port fails the whole suite on the way out.
  teardown do
    WebMock.disable_net_connect!(allow_localhost: true)
  end
end
