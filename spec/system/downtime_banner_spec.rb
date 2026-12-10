# frozen_string_literal: true
require "rails_helper"

RSpec.describe "Downtime banner", type: :system do
  before { given_the_service_is_open }

  it "warns users about the planned downtime while the banner is active" do
    given_the_downtime_banner_is_active
    when_i_visit_the_start_page
    then_i_see_the_planned_downtime_warning
  end

  it "hides the banner while it's inactive" do
    when_i_visit_the_start_page
    then_i_see_no_banner
  end

  private

  def given_the_service_is_open
    FeatureFlag.activate(:service_open)
  end

  def given_the_downtime_banner_is_active
    FeatureFlag.activate(:downtime_banner)
  end

  def when_i_visit_the_start_page
    visit root_path
  end

  def then_i_see_the_planned_downtime_warning
    banner = find(".govuk-notification-banner")

    aggregate_failures do
      expect(banner).to have_content("Important")
      # Not the times and date, which change with each booking
      expect(banner).to have_content("This service will be unavailable from")
      expect(banner).to have_content(
        "You will not be able to use the service during this time.",
      )
    end
  end

  def then_i_see_no_banner
    # The heading first, so the absence check runs against the loaded page.
    expect(page).to have_css("h1", text: "Find a lost teacher reference number")
    expect(page).to have_no_css(".govuk-notification-banner")
  end
end
